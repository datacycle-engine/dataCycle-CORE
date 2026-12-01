# frozen_string_literal: true

module DataCycleCore
  module Utility
    module DuplicateCandidate
      class Base
        include ActiveModel::Model
        extend DataCycleCore::Common::ArelBuilder

        FEATURE = DataCycleCore::Feature::DuplicateCandidate
        PARAMETERS = [].freeze
        # the pg_trgm setting `%` compares against, written through set_config (see write_setting)
        SIMILARITY_SETTING = 'pg_trgm.similarity_threshold'
        # the setting that lets Postgres plan a query with parallel workers (see similar_name_rows)
        PARALLEL_WORKERS_SETTING = 'max_parallel_workers_per_gather'
        # trigram similarity a name comparison has to reach; also the fallback for a template that
        # configures something SIMILARITY_SETTING cannot take (see supported_threshold)
        DEFAULT_SIMILARITY_THRESHOLD = 0.8
        # The highest score dc:duplicates:merge_duplicates[100,...] leaves alone, for a rule that pairs
        # contents by likeness rather than identity: a similar name (NameSimilarityAndClassification),
        # a near vector (EmbeddingDistance in datacycle-feature-embedding).
        MAX_INEXACT_SCORE = 99

        class << self
          # def duplicates(content:, **)
          #   raise NotImplementedError, "You must implement #{self.class}##{__method__}"
          # end

          def parameters(**)
            self::PARAMETERS
          end

          def identifier
            name.demodulize.underscore
          end

          def feature
            self::FEATURE
          end

          # The constant lookup reaches Ruby's own classes through the namespace -
          # Utility::DuplicateCandidate::Hash is ::Hash - so only a subclass of this one counts.
          #
          # @param identifier [String] a duplicate method as candidate rows and saved searches store
          #   it, e.g. 'only_title'
          # @return [Class, nil] its rule, nil for a method no loaded rule defines (see .human_name)
          def by_identifier(identifier)
            return unless identifier.to_s.match?(/\A[a-z][a-z0-9_]*\z/)

            rule = DataCycleCore::ModuleService.safe_load_module(identifier.to_s.classify, 'Utility::DuplicateCandidate')
            rule if rule.is_a?(::Class) && rule < Base
          end

          # The name the editor shows for a duplicate method. A candidate row or a saved search can
          # name one no loaded rule defines - one a gem renamed, from the restart until the data
          # migration renames its rows (#47886), or one of a gem the project dropped - and the page
          # listing it shows the identifier rather than failing.
          #
          # @param identifier [String]
          # @param locale [Symbol, String]
          # @return [String]
          def human_name(identifier, locale:)
            by_identifier(identifier)&.model_name&.human(count: 1, locale:) || identifier.to_s
          end

          def to_select_option(locale = DataCycleCore.ui_locales.first)
            DataCycleCore::Filter::SelectOption.new(
              id: identifier,
              name: model_name.human(count: 1, locale:),
              html_class: identifier,
              dc_tooltip: model_name.human(count: 1, locale:),
              class_key: identifier
            )
          end

          private

          # The other contents of the same template, restricted to the one translation a name
          # comparison may look at. Every rule that compares names builds on this, so the locale
          # rule is stated once, here.
          #
          # `content.name` resolves in the current locale and nothing else: Mobility runs without
          # its fallbacks plugin (config/initializers/mobility.rb) and lib/data_cycle_core/engine.rb sets
          # `config.i18n.fallbacks = false`. Mobility does not restrict the other side of the
          # comparison for us. Its query plugin - `Thing.default_scope { i18n }` - rewrites a
          # predicate only where the predicate names a translated attribute, `slug` or `content`:
          # `Thing.where(slug: 'x')` joins `thing_translations_de ... AND locale = 'de'`, while
          # these rules compare `thing_translations.content ->> 'name'`, raw SQL the plugin never
          # sees. `Thing.joins(:translations).where(template_name: ...)` therefore emits no locale
          # predicate at all, and that join carried every locale of every other content, scoring
          # two contents alike that agree in no single language.
          #
          # Content::Searchable#with_translation already spells out the predicate the join needs,
          # so this only adds the template and drops the content itself.
          #
          # Which locale it is does not depend on the caller:
          # Feature::DuplicateCandidate.find_duplicates pins every stored recomputation to the
          # default locale.
          #
          # The pair this closes, and the measurements behind comparing one locale rather than
          # demanding agreement in all of them, are in
          # test/models/utility/duplicate_candidate/only_title_test.rb.
          #
          # @param content [DataCycleCore::Thing] the content candidates are computed for
          # @return [ActiveRecord::Relation] things of the same template, joined to their
          #   translation in the current locale, excluding +content+ itself
          def same_locale_scope(content)
            DataCycleCore::Thing
              .with_translation
              .where(template_name: content.template_name)
              .where.not(id: content.id)
          end

          # The content's own concepts that belong to the trees configured next to the module list,
          # which is the half OnlyNameAndClassification and NameSimilarityAndClassification have in
          # common - one asks it of a name it matched exactly, the other of one it matched by
          # trigram similarity, and a change to the lookup is a change to both.
          #
          #   :duplicate_candidate:
          #     :tree_labels:
          #       - Feratel - Orte
          #
          # @param content [DataCycleCore::Thing] the content candidates are computed for
          # @return [Array<String>] ids of the content's concepts that belong to a configured tree,
          #   empty when no tree is configured or the content carries none of them
          def shared_concept_ids(content)
            tree_labels = Array.wrap(feature.configuration(content)['tree_labels']).compact_blank
            return [] if tree_labels.blank?

            DataCycleCore::ConceptContent
              .with_content(content.id)
              .with_concept_ids(DataCycleCore::Concept.for_tree(tree_labels).select(:id))
              .pluck(:concept_id)
          end

          # The contents whose name is within +threshold+ trigram similarity of this one, as
          # [id, name, similarity] triples. NameSimilarity, NameSimilarityAndClassification and
          # DataMetricHamming ask this; a block narrows the scope further (the concept restriction
          # of NameSimilarityAndClassification, the place of DataMetricHamming).
          #
          # `%` rather than `similarity(...) >= ?`, because only the operator reaches
          # thing_translations_name_gin_idx, and these rules run for every saved content. What `%`
          # compares against is SIMILARITY_SETTING, a session setting rather than an operand, so the
          # threshold has to be taken back off the connection afterwards. Feature::DuplicateCandidate
          # .find_duplicates runs the template's remaining rules after this one, so a caller may
          # already hold a transaction: `requires_new: true` makes this a savepoint in that case,
          # and only rolling a savepoint back undoes a transaction local setting - releasing one
          # does not. Hence the Rollback rather than falling out of the block; nothing but the
          # settings is written inside it.
          #
          # Without parallel workers, because the planner guesses how many names `%` matches from the
          # most common ones: 'N.N.' is a tenth of all names of one instance, and an Organization of
          # that name drew Gather + Parallel Hash Right Anti Join over every primary geometry. A
          # parallel plan takes dynamic shared memory, which dc:duplicates:create_duplicates ran out
          # of (`PG::DiskFull: could not resize shared memory segment`), and one name gains nothing
          # from it.
          #
          # @param content [DataCycleCore::Thing] the content candidates are computed for
          # @param threshold [Numeric, String, nil] minimum trigram similarity; anything outside
          #   0 < threshold <= 1 is replaced by DEFAULT_SIMILARITY_THRESHOLD
          # @yieldparam scope [ActiveRecord::Relation] the similarity scope, to narrow further
          # @return [Array<Array>] one [id, name, similarity] triple per match
          def similar_name_rows(content, threshold: DEFAULT_SIMILARITY_THRESHOLD)
            rows = []

            ActiveRecord::Base.transaction(requires_new: true) do
              write_setting(SIMILARITY_SETTING, supported_threshold(threshold))
              write_setting(PARALLEL_WORKERS_SETTING, 0)

              scope = same_locale_scope(content).where(name_matches(content.name))
              scope = yield(scope) if block_given?

              rows = scope.pluck(:id, translated_name, name_similarity(content.name))

              raise ActiveRecord::Rollback
            end

            rows
          end

          # `(thing_translations.content ->> 'name')`, the expression
          # thing_translations_name_gin_idx is built on. The `%` filter and the similarity
          # projection compare against the same one, so it is built once here instead of being
          # spelled out in two SQL strings that would have to be kept in step.
          #
          # The Grouping is load bearing, not decoration: Postgres gives `%` a higher precedence
          # than `->>`, so `content ->> 'name' % 'Auenhütte'` parses as
          # `content ->> ('name' % 'Auenhütte')` and fails with
          # `operator does not exist: jsonb ->> boolean`.
          #
          # @return [Arel::Nodes::Grouping] the translated name, as SQL sees it
          def translated_name
            Arel::Nodes::Grouping.new(
              Arel::Nodes::InfixOperation.new('->>', Arel.sql('thing_translations.content'), quoted('name'))
            )
          end

          # @param name [String] the name to compare against, e.g. 'Auenhütte Hirschegg'
          # @return [Arel::Nodes::InfixOperation] `(<name>) % '<value>'`, the indexed trigram filter
          def name_matches(name)
            Arel::Nodes::InfixOperation.new('%', translated_name, quoted(name))
          end

          # @param name [String] the name to compare against, e.g. 'Auenhütte Hirschegg'
          # @return [Arel::Nodes::NamedFunction] `similarity((<name>), '<value>')`, the 0 .. 1 score
          #   that `%` compares to the threshold
          def name_similarity(name)
            Arel::Nodes::NamedFunction.new('similarity', [translated_name, quoted(name)])
          end

          # set_config's third argument is the `LOCAL` of `SET LOCAL`: the value belongs to the
          # current transaction rather than to the connection, which is what lets similar_name_rows
          # take it back off by rolling its savepoint back. The function rather than the statement
          # because the value travels as a bind parameter that way - `SET LOCAL` is utility syntax
          # taking no parameter, and the interpolation it forces is what brakeman reports as SQL
          # Injection.
          #
          # `exec_query` rather than `select_value`: the query cache the executor turns on around a
          # request or a job caches anything shaped like a SELECT, and this is. A repeat with the
          # same binds answered from the cache would leave the threshold at whatever the connection
          # carries - a repeat Feature::DuplicateCandidate.find_duplicates produces whenever two
          # rules of one template ask for the same threshold.
          #
          # @param name [String] a configuration parameter, e.g. SIMILARITY_SETTING
          # @param value [Numeric] the value to apply for the rest of the transaction
          # @return [String] the value now in effect, as set_config reports it
          def write_setting(name, value)
            ActiveRecord::Base.connection.exec_query(
              'SELECT set_config($1, $2, true)',
              'write setting',
              [setting_bind(name), setting_bind(value&.to_s)]
            ).rows.dig(0, 0)
          end

          # @param value [String, nil] the bind's value; both of set_config's arguments are text
          # @return [ActiveRecord::Relation::QueryAttribute] a bind parameter for the statements above
          def setting_bind(value)
            ActiveRecord::Relation::QueryAttribute.new('setting', value, ActiveRecord::Type::String.new)
          end

          # SIMILARITY_SETTING takes a 0 .. 1 setting and Postgres raises outside that, which would
          # abort the transaction the candidates are computed in - so a value pg_trgm cannot take
          # falls back here rather than failing every save of the template. This is the guard behind
          # Feature::DuplicateCandidate.parameter_errors, which rejects a `similarity_min_score` or a
          # `name_min_score` outside that domain: at import for a template (TemplateHeaderContract),
          # and by `dc:features:validate` for features.yml.
          #
          # @param threshold [Numeric, String, nil] whatever the template configured
          # @return [Float] +threshold+ when pg_trgm can take it, DEFAULT_SIMILARITY_THRESHOLD
          #   otherwise. `Float(..., exception: false)` covers the non-numbers as well - a Hash, an
          #   Array and `true` all come back nil rather than raising.
          def supported_threshold(threshold)
            configured = Float(threshold, exception: false)

            configured&.positive? && configured <= 1 ? configured : DEFAULT_SIMILARITY_THRESHOLD
          end

          # The rows find_duplicates expects from a rule that scores every match it finds alike:
          # one per matched content, tagged with this rule's identifier. Rules whose score varies
          # per match build their rows themselves, so they do not come through here.
          # @param thing_ids [Array<String>] ids of the matched contents
          # @param score [Integer] the rule's confidence in a match, 0-100
          # @return [Array<Hash>]
          def candidate_rows(thing_ids, score:)
            thing_ids.uniq.map { |id| { thing_duplicate_id: id, method: identifier, score: } }
          end
        end
      end
    end
  end
end
