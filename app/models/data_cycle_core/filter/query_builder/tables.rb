# frozen_string_literal: true

module DataCycleCore
  module Filter
    class QueryBuilder
      # The Arel tables the filter methods build their SQL from, e.g. thing[:external_key] for
      # "things"."external_key".
      module Tables
        private

        def concept_content
          DataCycleCore::ConceptContent.arel_table
        end

        def concept
          Concept.arel_table
        end

        def watch_list_data_hash
          DataCycleCore::WatchListDataHash.arel_table
        end

        def content_content
          DataCycleCore::ContentContent.arel_table
        end

        def content_content_link
          DataCycleCore::ContentContent::Link.arel_table
        end

        def search
          DataCycleCore::Search.arel_table
        end

        def schedule
          DataCycleCore::Schedule.arel_table
        end

        def thing
          DataCycleCore::Thing.arel_table
        end

        def thing_history_table
          DataCycleCore::Thing::History.arel_table
        end

        def thing_translations
          DataCycleCore::Thing::Translation.arel_table
        end

        def concept_polygon
          DataCycleCore::ConceptPolygon.arel_table
        end

        def duplicate_candidate
          DataCycleCore::Thing::DuplicateCandidate.arel_table
        end

        def thing_duplicate
          DataCycleCore::ThingDuplicate.arel_table
        end

        def external_system_sync
          DataCycleCore::ExternalSystemSync.arel_table
        end

        def external_system_table
          DataCycleCore::ExternalSystem.arel_table
        end

        def subscription
          DataCycleCore::Subscription.arel_table
        end

        def thing_template
          DataCycleCore::ThingTemplate.arel_table
        end

        def pg_dict_mapping
          DataCycleCore::PgDictMapping.arel_table
        end

        def user_table
          DataCycleCore::User.arel_table
        end

        def ccc_table
          DataCycleCore::CollectedConceptContent.arel_table
        end

        def geometries_table
          DataCycleCore::Geometry.arel_table
        end

        def generate_thing_alias
          thing.alias("th_#{SecureRandom.hex(5)}")
        end
      end
    end
  end
end
