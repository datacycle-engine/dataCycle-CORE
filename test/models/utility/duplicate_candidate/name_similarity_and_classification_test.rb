# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Utility
    module DuplicateCandidate
      # The pairs #37010 asks for differ by a single comma - "Auenhütte Hirschegg" /
      # "Auenhütte, Hirschegg" and "Burg Hotel Oberlech" / "Burg Hotel, Oberlech". Every exact rule
      # reads those as two names, so no candidate row existed at all. pg_trgm ignores the
      # punctuation and scores both pairs 1.0, which is why the score is capped: at 100 the nightly
      # `dc:duplicates:merge_duplicates[100,...]` would merge them unattended.
      class NameSimilarityAndClassificationTest < DataCycleCore::TestCases::ActiveSupportTestCase
        SUBJECT = DataCycleCore::Utility::DuplicateCandidate::NameSimilarityAndClassification
        SETTING = DataCycleCore::Utility::DuplicateCandidate::Base::SIMILARITY_SETTING
        TEMPLATE = 'Artikel'

        # configures the rule on Artikel (name + a `tags` property on the Tags tree) and restores the
        # template afterwards, so no other test in the process sees the feature switched on
        before(:all) do
          @original_schema = DataCycleCore::ThingTemplate.find_by(template_name: TEMPLATE).schema
          configure_rule
          @tag_a, @tag_b = DataCycleCore::Concept.for_tree('Tags').first(2).map(&:id)
        end

        after(:all) do
          DataCycleCore::ThingTemplate.upsert_all([{ template_name: TEMPLATE, schema: @original_schema }], unique_by: :template_name)
          DataCycleCore::ThingTemplate.reset_template_caches!
        end

        # `upsert_all` bypasses the after_commit hook that normally drops the process level template
        # cache, so a schema written here only takes effect once that cache is reset by hand.
        def configure_rule(parameters = nil)
          duplicate_candidate = { 'allowed' => true, 'tree_labels' => ['Tags'], 'module' => ['NameSimilarityAndClassification'] }
          duplicate_candidate['parameters'] = parameters if parameters
          schema = @original_schema.deep_merge('features' => { 'duplicate_candidate' => duplicate_candidate })

          DataCycleCore::ThingTemplate.upsert_all([{ template_name: TEMPLATE, schema: }], unique_by: :template_name)
          DataCycleCore::ThingTemplate.reset_template_caches!
        end

        def with_similarity_min_score(value)
          configure_rule('similarity_min_score' => value)
          yield
        ensure
          configure_rule
        end

        def header_error(parameters)
          result = DataCycleCore::MasterData::Templates::TemplateHeaderContract.new.call(
            data: {
              name: TEMPLATE, type: 'object', content_type: 'entity', schema_ancestors: ['Thing'],
              features: { duplicate_candidate: { allowed: true, module: [SUBJECT.name.demodulize], parameters: } },
              properties: { id: {}, external_key: {}, dummy: {} }
            }
          )

          result.errors.to_h.dig(:data, :features, :duplicate_candidate, :parameters)
        end

        def article(name:, tags: [], en: nil)
          content = DataCycleCore::Thing.new(template_name: TEMPLATE)
          content.save!(touch: false)
          content.set_data_hash(data_hash: { 'name' => name, 'tags' => tags }, prevent_history: true)
          I18n.with_locale(:en) { content.set_data_hash(data_hash: { 'name' => en }, partial_update: true, prevent_history: true) } if en
          content.reload

          # most cases below assert an absence, which a helper that had quietly stopped writing one
          # of the two names would satisfy for the wrong reason
          assert_equal name, content.name
          assert_equal en, I18n.with_locale(:en) { content.name } if en

          content
        end

        # `select` rather than `find`: this rule maps its own rows instead of going through
        # Base.candidate_rows, which uniqs, and collect_duplicates would swallow a second row for
        # the same pair silently - so the assertions have to be able to see one.
        def rows_for(content, duplicate)
          Array.wrap(SUBJECT.duplicates(content:)).select { |r| r[:thing_duplicate_id] == duplicate.id }
        end

        def row_for(content, duplicate)
          rows = rows_for(content, duplicate)

          assert_operator rows.size, :<=, 1, 'the module reported the same pair more than once'
          rows.first
        end

        test 'a name differing only by a comma is a candidate, scored below the merge threshold' do
          first = article(name: 'Auenhütte Hirschegg', tags: [@tag_a])
          second = article(name: 'Auenhütte, Hirschegg', tags: [@tag_a])

          assert_equal({ thing_duplicate_id: second.id, method: 'name_similarity_and_classification', score: 99 },
                       row_for(first, second))
          assert_equal({ thing_duplicate_id: first.id, method: 'name_similarity_and_classification', score: 99 },
                       row_for(second, first))
        end

        # the second pair from the ticket, to pin that the cap is not a property of one string
        test 'the second ticket pair is scored 99 as well' do
          first = article(name: 'Burg Hotel Oberlech', tags: [@tag_a])
          second = article(name: 'Burg Hotel, Oberlech', tags: [@tag_a])

          assert_equal 99, row_for(first, second)[:score]
        end

        # trigram similarity of two equal strings is 1.0, so the cap has to know the difference
        # between "scores 1.0" and "is the same name" - this is the pair OnlyNameAndClassification
        # reports at 100 too, and the only one this rule is allowed to reach 100 for
        test 'a character identical name is scored 100' do
          first = article(name: 'Pfarrkirche', tags: [@tag_a])
          second = article(name: 'Pfarrkirche', tags: [@tag_a])

          assert_equal 100, row_for(first, second)[:score]
        end

        test 'a similar name without a shared classification is not a candidate' do
          first = article(name: 'Auenhütte Hirschegg', tags: [@tag_a])
          second = article(name: 'Auenhütte, Hirschegg', tags: [@tag_b])

          assert_nil row_for(first, second)
        end

        test 'a dissimilar name with a shared classification is not a candidate' do
          first = article(name: 'Auenhütte Hirschegg', tags: [@tag_a])
          second = article(name: 'Voellig Anderer Name Ohne Bezug', tags: [@tag_a])

          assert_nil row_for(first, second)
        end

        # similarity 0.77: below the rule's 0.8, but above Postgres' own default of 0.3, so this
        # fails unless the threshold is actually set for the query
        test 'a name below the similarity threshold is not a candidate' do
          first = article(name: 'Kapelle Oberlech', tags: [@tag_a])
          second = article(name: 'Kapelle Oberlech Dorf', tags: [@tag_a])

          assert_nil row_for(first, second)
        end

        # the name half is locale bound like every other name rule - see OnlyTitleTest for why.
        # The inclusion is what keeps the exclusion honest: without it a rule that returned nothing
        # at all under :en would pass.
        test 'the rule compares the name in the current locale' do
          first = article(name: 'Alpha Haus', tags: [@tag_a], en: 'Beta Haus')
          crossing = article(name: 'Beta Haus', tags: [@tag_a], en: 'Gamma Haus')
          agreeing = article(name: 'Delta Haus', tags: [@tag_a], en: 'Beta, Haus')

          I18n.with_locale(:en) do
            assert_nil row_for(first.reload, crossing)
            assert_equal 99, row_for(first.reload, agreeing)[:score]
          end
        end

        # the pair that would be reported twice by a scope reaching both translations of the same
        # content - this rule builds its rows itself, so nothing downstream would uniq them
        test 'a pair agreeing in two locales is reported once' do
          first = article(name: 'Auenhütte Hirschegg', tags: [@tag_a], en: 'Auenhütte Hirschegg')
          second = article(name: 'Auenhütte, Hirschegg', tags: [@tag_a], en: 'Auenhütte, Hirschegg')

          assert_equal 1, rows_for(first, second).size
        end

        test 'a content without a concept of the configured trees yields no candidates' do
          first = article(name: 'Ohne Klassifizierung')
          article(name: 'Ohne Klassifizierung', tags: [@tag_a])

          assert_nil SUBJECT.duplicates(content: first)
        end

        # the case that covers the name guard: this content does carry a concept, so nothing but
        # `content.name.blank?` stops it - delete that guard and it returns [] rather than nil
        test 'a content without a name in the current locale yields no candidates' do
          first = article(name: 'Ohne Englische Uebersetzung', tags: [@tag_a])
          article(name: 'Ohne Englische Uebersetzung', tags: [@tag_a])

          I18n.with_locale(:en) { assert_nil SUBJECT.duplicates(content: first.reload) }
        end

        # what the ticket actually asks for: the pair has to reach the detail page, which reads the
        # stored rows rather than calling the module
        test 'the candidate is stored and carries this rule as its method' do
          first = article(name: 'Auenhütte Hirschegg', tags: [@tag_a])
          second = article(name: 'Auenhütte, Hirschegg', tags: [@tag_a])
          first.create_duplicate_candidates

          stored = first.duplicate_candidates.reload.map { |c| [c.duplicate_id, c.duplicate_method, c.score.to_i] }

          assert_equal [[second.id, 'name_similarity_and_classification', 99]], stored
        end

        # A transaction local setting belongs to the transaction, not to the block, and releasing a
        # savepoint does not undo it - only rolling one back does. Left behind, this rule's
        # threshold would silently retune every later `%` in the caller's transaction, including the
        # rules collect_duplicates runs next. The caller's own value is set here rather than read,
        # so the assertion names what has to come back instead of whatever the session carried.
        test 'the trigram threshold does not leak into the caller transaction' do
          first = article(name: 'Auenhütte Hirschegg', tags: [@tag_a])
          article(name: 'Auenhütte, Hirschegg', tags: [@tag_a])

          ActiveRecord::Base.transaction do
            SUBJECT.send(:write_setting, SETTING, 0.55)
            SUBJECT.duplicates(content: first)

            assert_equal '0.55', ActiveRecord::Base.connection.select_value("SHOW #{SETTING}")
          end
        end

        # `SELECT set_config(...)` is shaped like a SELECT, so the query cache - on by default -
        # answers a repeat of it from the cache instead of running it, and the setting the statement
        # exists to change never changes. Two rules of one template asking for the same threshold is
        # that repeat; writing 0.55, then 0.9, then 0.55 again is the smallest shape that shows it,
        # because the third call repeats the first one's binds.
        test 'writing a threshold twice is not answered from the query cache' do
          ActiveRecord::Base.transaction do
            SUBJECT.send(:write_setting, SETTING, 0.55)
            SUBJECT.send(:write_setting, SETTING, 0.9)
            SUBJECT.send(:write_setting, SETTING, 0.55)

            assert_equal '0.55', ActiveRecord::Base.connection.select_value("SHOW #{SETTING}")
          end
        end

        # pg_trgm returns a real, which arrives as the shortest round-tripping decimal string, so
        # 0.58 * 100 is 57.99999999999999 - truncating would record a pair matched at exactly the
        # configured threshold as sitting below it. No fixture can reach this: the similarities the
        # cases above produce are all values where truncation and rounding agree.
        test 'the score rounds rather than truncates' do
          assert_equal 58, SUBJECT.send(:score_for, 'Auenhütte Hirschegg', '0.58', 'Auenhütte, Hirschegg')
        end

        # the classification half only stays fresh if a change to it re-enqueues the recalculation
        test 'parameters cover the name and the classification properties of the template' do
          content = article(name: 'Parameter Probe', tags: [@tag_a])

          assert_includes SUBJECT.parameters(content:), 'name'
          assert_includes SUBJECT.parameters(content:), 'tags'
          assert_includes DataCycleCore::Feature::DuplicateCandidate.combined_parameters(content), 'tags'
        end

        # the same 0.77 pair the default threshold rejects. The contents are built inside the block
        # because a Thing memoizes its thing_template, and with it the schema Feature::Base keys its
        # configuration on - one built beforehand would still answer with the previous setting.
        test 'a lowered similarity_min_score widens the rule' do
          with_similarity_min_score(0.7) do
            first = article(name: 'Kapelle Oberlech', tags: [@tag_a])
            second = article(name: 'Kapelle Oberlech Dorf', tags: [@tag_a])

            assert_equal({ thing_duplicate_id: second.id, method: 'name_similarity_and_classification', score: 77 },
                         row_for(first, second))
          end
        end

        # `pg_trgm.similarity_threshold` is a 0 .. 1 setting and Postgres raises outside it, so a
        # value on the 0-100 scale the rest of this feature speaks has to fall back rather than
        # abort every recomputation of the template - and a 0 has to fall back rather than pair
        # every content sharing a concept. This is the guard; the contract below is the report.
        test 'a similarity_min_score outside the valid range falls back to the default' do
          [80, 0, '', '0,8', 'abc', nil].each do |value|
            with_similarity_min_score(value) do
              first = article(name: 'Kapelle Oberlech', tags: [@tag_a])
              second = article(name: 'Kapelle Oberlech Dorf', tags: [@tag_a])

              assert_nil row_for(first, second), "similarity_min_score #{value.inspect} did not fall back to the default"
            end
          end
        end

        # the fallback above cannot tell the template author anything - `rake dc:templates:validate`
        # is where a mis-scaled threshold has to be reported, or the setting silently does nothing
        test 'a similarity_min_score outside the valid range is rejected at import' do
          assert_nil header_error(similarity_min_score: 0.8)
          assert_nil header_error(name_min_score: 0.6), 'the parameter of another rule was validated as this one'

          [80, 0, -1, '0,8', 'abc'].each do |value|
            assert_not_nil header_error(similarity_min_score: value), "similarity_min_score #{value.inspect} passed validation"
          end
        end
      end
    end
  end
end
