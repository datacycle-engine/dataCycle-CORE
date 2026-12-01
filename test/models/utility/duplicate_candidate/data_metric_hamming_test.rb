# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Utility
    module DuplicateCandidate
      # The module had no coverage when it was moved onto Base.same_locale_scope, so these cases pin
      # the behaviour that move could have changed: the trigram pre-filter on the name, and the
      # locale it reads that name in. See OnlyTitleTest for the locale rule itself.
      class DataMetricHammingTest < DataCycleCore::TestCases::ActiveSupportTestCase
        SUBJECT = DataCycleCore::Utility::DuplicateCandidate::DataMetricHamming
        PARALLEL_WORKERS = DataCycleCore::Utility::DuplicateCandidate::Base::PARALLEL_WORKERS_SETTING
        TEMPLATE = 'Örtlichkeit'

        before(:all) do
          @original_schema = DataCycleCore::ThingTemplate.find_by(template_name: TEMPLATE).schema
          configure_rule
        end

        after(:all) do
          DataCycleCore::ThingTemplate.upsert_all([{ template_name: TEMPLATE, schema: @original_schema }], unique_by: :template_name)
          DataCycleCore::ThingTemplate.reset_template_caches!
        end

        # `upsert_all` bypasses the after_commit hook that drops the process level template cache,
        # so the parameters written here only reach duplicate_parameter once that cache is reset
        def configure_rule(parameters = nil)
          duplicate_candidate = { 'allowed' => true, 'module' => ['DataMetricHamming'] }
          duplicate_candidate['parameters'] = parameters if parameters
          schema = @original_schema.deep_merge('features' => { 'duplicate_candidate' => duplicate_candidate })

          DataCycleCore::ThingTemplate.upsert_all([{ template_name: TEMPLATE, schema: }], unique_by: :template_name)
          DataCycleCore::ThingTemplate.reset_template_caches!
        end

        # A Thing memoizes its thing_template, and with it the configuration duplicate_parameter
        # reads, so the contents of a case have to be built inside the block.
        def with_name_min_score(value)
          configure_rule('name_min_score' => value)
          yield
        ensure
          configure_rule
        end

        def place(de:, en: nil, **properties)
          content = DataCycleCore::Thing.new(template_name: TEMPLATE)
          content.save!(touch: false)
          content.set_data_hash(data_hash: { 'name' => de }.merge(properties.stringify_keys), prevent_history: true)
          I18n.with_locale(:en) { content.set_data_hash(data_hash: { 'name' => en }, partial_update: true, prevent_history: true) } if en

          content.reload
        end

        # longitude 8.0, latitude 49.5 + +north+: a +north+ of 0.0005 lies 56 m away, 0.01 lies 1.1 km
        def point(north: 0)
          RGeo::Geographic.spherical_factory(srid: 4326).point(8.0, 49.5 + north)
        end

        def candidate_ids(content)
          Array.wrap(SUBJECT.duplicates(content:)).pluck(:thing_duplicate_id)
        end

        def row_for(content, duplicate)
          Array.wrap(SUBJECT.duplicates(content:)).find { |r| r[:thing_duplicate_id] == duplicate.id }
        end

        test 'an identical name and an identical schema are a candidate pair scored 100' do
          first = place(de: 'Hamming Gleich')
          second = place(de: 'Hamming Gleich')

          assert_equal({ thing_duplicate_id: second.id, method: 'data_metric_hamming', score: 100 }, row_for(first, second))
        end

        # the schema half of the rule, which the name filter cannot express: WEIGHTING (5) per
        # differing property over the 28 scored properties of Örtlichkeit, against the default
        # content_min_score of 80. One property apart still scores 82, two fall to 64.
        test 'a pair one scored property apart stays above content_min_score' do
          first = place(de: 'Hamming Schwelle')
          second = place(de: 'Hamming Schwelle', description: 'Nur hier gesetzt')

          assert_equal 82, row_for(first, second)&.fetch(:score)
        end

        test 'a pair two scored properties apart falls below content_min_score' do
          first = place(de: 'Hamming Schwelle Zwei')
          second = place(de: 'Hamming Schwelle Zwei', description: 'Nur hier gesetzt', text: 'Und hier auch')

          assert_not_includes candidate_ids(first), second.id
        end

        # the place half of the rule: the differing location is the one scored property apart, so
        # each of the next three pairs would score 82 and be a candidate without the place
        test 'a content within DISTANCE_METERS of the primary geometry is a candidate' do
          first = place(de: 'Hamming Nah', location: point)
          second = place(de: 'Hamming Nah', location: point(north: 0.0005))

          assert_equal 82, row_for(first, second)&.fetch(:score)
        end

        test 'a content further than DISTANCE_METERS away is not a candidate' do
          first = place(de: 'Hamming Fern', location: point)
          second = place(de: 'Hamming Fern', location: point(north: 0.01))

          assert_not_includes candidate_ids(first), second.id
        end

        test 'a content with a primary geometry is not a candidate of one without' do
          first = place(de: 'Hamming Ohne Ort')
          second = place(de: 'Hamming Ohne Ort', location: point)

          assert_not_includes candidate_ids(first), second.id
        end

        # see DataMetricHamming.duplicates for what `similarity(...) > ?` cost on a full template
        test 'the name is narrowed by the trigram operator thing_translations_name_gin_idx answers' do
          first = place(de: 'Hamming Index')
          place(de: 'Hamming Index')

          assert_queries_match(/\(thing_translations\.content ->> 'name'\) % /) { SUBJECT.duplicates(content: first) }
        end

        # see Base.similar_name_rows for the parallel plan an Organization named 'N.N.' drew; the block
        # is where this rule adds the place, so it sees what the candidate query is planned with
        test 'the candidate query is planned without parallel workers, and only that query' do
          first = place(de: 'Hamming Seriell')
          planned_with = nil

          ActiveRecord::Base.transaction do
            SUBJECT.send(:write_setting, PARALLEL_WORKERS, 3)
            SUBJECT.send(:similar_name_rows, first) do |scope|
              planned_with = ActiveRecord::Base.connection.select_value("SHOW #{PARALLEL_WORKERS}")
              scope
            end

            assert_equal '0', planned_with
            assert_equal '3', ActiveRecord::Base.connection.select_value("SHOW #{PARALLEL_WORKERS}")
          end
        end

        # 'Kapelle Oberlech' and 'Kapelle Oberlech Dorf' are 0.77 alike, below the default of 0.8
        test 'a lowered name_min_score widens the name filter' do
          with_name_min_score(0.7) do
            first = place(de: 'Kapelle Oberlech')
            second = place(de: 'Kapelle Oberlech Dorf')

            assert_includes candidate_ids(first), second.id
          end
        end

        # Base.supported_threshold, as for similarity_min_score: 80 is a value of the 0-100 scale,
        # and 0 would let every name sharing a single trigram through
        test 'a name_min_score outside the valid range falls back to the default' do
          [80, 0, 'abc', nil].each do |value|
            with_name_min_score(value) do
              first = place(de: 'Kapelle Oberlech')
              second = place(de: 'Kapelle Oberlech Dorf')

              assert_not_includes candidate_ids(first), second.id, "name_min_score #{value.inspect} did not fall back to the default"
            end
          end
        end

        test 'a dissimilar name is not a candidate' do
          first = place(de: 'Hamming Eins')
          second = place(de: 'Voellig Anderer Name Ohne Bezug')

          assert_not_includes candidate_ids(first), second.id
        end

        # The case the hard-coded 'de' produced: read in English, the subject's name was scored
        # against the other content's German translation. Under :de the literal and the current
        # locale agreed, so only a run in another locale tells the two apart.
        test 'the name is scored against the same locale, not against the German translation' do
          first = place(de: 'Kirche Hirschegg', en: 'Church Hirschegg')
          second = place(de: 'Church Hirschegg', en: 'Etwas Voellig Anderes')

          I18n.with_locale(:en) { assert_not_includes candidate_ids(first.reload), second.id }
        end

        test 'a candidate matching in the current locale is still found there' do
          first = place(de: 'Kapelle Oberlech', en: 'Chapel Oberlech')
          second = place(de: 'Etwas Voellig Anderes', en: 'Chapel Oberlech')

          I18n.with_locale(:en) { assert_includes candidate_ids(first.reload), second.id }
        end

        test 'a content without a name in the current locale yields no candidates' do
          first = place(de: 'Hamming Ohne Englisch')
          place(de: 'Hamming Ohne Englisch')

          I18n.with_locale(:en) { assert_nil SUBJECT.duplicates(content: first.reload) }
        end

        test 'duplicates returns nil for a content without a name' do
          assert_nil SUBJECT.duplicates(content: struct_double(name: nil))
        end
      end
    end
  end
end
