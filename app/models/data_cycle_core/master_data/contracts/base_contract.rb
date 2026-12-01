# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module Contracts
      class BaseContract < Dry::Validation::Contract
        config.validate_keys = true
        config.messages.default_locale = :en
        config.messages.backend = :i18n

        BASE = Dry::Schema.Params do
          optional(:format).value(:symbol)
          optional(:controller).filled(:string)
          optional(:action).filled(:string)
          optional(:api_subversion).filled(:string)
          optional(:token).filled(:string)
          optional(:id).filled(:string)
          optional(:timeseries).filled(:string)
          optional(:dataFormat).filled(:string)
          optional(:search).value(:string)
          optional(:limit).value(:integer)
          optional(:weight).filled(:api_weight_string?)
        end

        EXTERNAL_IDENTITY = Dry::Schema.Params do
          optional(:external_keys).filled(:string)
          optional(:external_source_id).filled(:uuid_or_list_of_uuid?)
        end

        CONTENT = Dry::Schema.Params do
          optional(:uuid).filled(:array).each(:string)
          optional(:uuids).filled(:string)
          optional(:content_id) { str? | array? }
        end

        CLASSIFICATIONS = Dry::Schema.Params do
          optional(:classification_id).filled(:string)
          optional(:classification_ids).filled(:string)
          optional(:classificationIds).filled(:string)
          optional(:classification_tree_label_id).filled(:uuid_or_list_of_uuid?)
        end

        BASE_JSON_API = Dry::Schema.Params do
          optional(:language).filled(:string)
          optional(:sort).filled(:api_sort_parameter?)
          optional(:fields).filled(:fields_wildcard?)
          optional(:include).filled(:string)
          optional(:classification_trees) { uuid_or_list_of_uuid? | (array? & each(:uuid_or_list_of_uuid?)) }
          optional(:classificationTrees) { uuid_or_list_of_uuid? | (array? & each(:uuid_or_list_of_uuid?)) }
        end

        BASE_MVT_API = Dry::Schema.Params do
          optional(:x).value(:integer)
          optional(:y).value(:integer)
          optional(:z).value(:integer)
          optional(:bbox).value(:bool)
          optional(:layerName).value(:string)
          optional(:clusterLayerName).value(:string)
          optional(:cache).value(:bool)
          optional(:cluster).value(:bool)
          optional(:clusterLines).value(:bool)
          optional(:clusterPolygons).value(:bool)
          optional(:clusterItems).value(:bool)
          optional(:clusterMaxZoom).value(:integer) { gteq?(0) }
          optional(:clusterMinPoints).value(:integer) { gt?(0) }
          optional(:clusterMaxDistance).value(:decimal) { gt?(0) }
          optional(:clusterMaxDistanceDividend).value(:decimal) { gt?(0) }
          optional(:clusterMaxDistanceDivisor).value(:decimal) { gt?(0) }
          optional(:startPointsOnly).value(:bool)
        end

        WATCHLIST = Dry::Schema.Params do
          optional(:sl).filled(:string)
          optional(:user_email).filled(:string)
          optional(:thing_id).filled(:string)
        end

        PAGE = Dry::Schema.Params do
          optional(:size).value(:integer, gteq?: 1)
          optional(:number).value(:integer, gteq?: 1)
          optional(:limit).value(:integer, gteq?: 1)
          optional(:offset).value(:integer, gteq?: 0)
        end

        SECTION = Dry::Schema.Params do
          optional(:@graph).value(:integer, included_in?: [0, 1])
          optional(:@context).value(:integer, included_in?: [0, 1])
          optional(:meta).value(:integer, included_in?: [0, 1])
          optional(:links).value(:integer, included_in?: [0, 1])
        end

        CLASSIFICATIONS_FILTER = Dry::Schema.Params do
          optional(:withSubtree).value(:array, min_size?: 1).each(:uuid_or_list_of_uuid?)
          optional(:withoutSubtree).value(:array, min_size?: 1).each(:uuid_or_list_of_uuid?)
        end

        GEO_FILTER = Dry::Schema.Params do
          optional(:box).value(:array, size?: 4).each { str? | int? | float? }
          optional(:perimeter).value(:array, size?: 3).each { str? | int? | float? }
          optional(:shapes).value(:array, min_size?: 1).each(:uuid?)
          optional(:geoShape).hash do
            # GeoJSON must be provided as a string, as Dry::Schema cannot validate nested Arrays with validate_keys yet
            optional(:line).filled(:string)
            optional(:polygon).filled(:string)
          end
        end

        # A relative bound as the dashboard's in_schedule filter stores it, resolved against
        # Time.zone.now by Filter::Common::Date#relative_to_absolute_date: {n: 7, unit: 'day', mode: 'p'}
        # is "in 7 days", mode 'm' (the default) counts back.
        RELATIVE_DATE = Dry::Schema.Params do
          required(:n).filled(:integer, gteq?: 0)
          optional(:unit).filled(:string, included_in?: DataCycleCore::Filter::Common::Date::RELATIVE_DATE_UNITS)
          optional(:mode).filled(:string, included_in?: DataCycleCore::Filter::Common::Date::RELATIVE_DATE_MODES)
        end

        DATE_BOUNDS = Dry::Schema.Params do
          optional(:min).filled { str? | hash(RELATIVE_DATE) }
          optional(:max).filled { str? | hash(RELATIVE_DATE) }
        end

        TIME_FILTER = Dry::Schema.Params do
          optional(:in).hash do
            optional(:min).filled(:string)
            optional(:max).filled(:string)
          end
        end

        ATTRIBUTE_FILTER = Dry::Schema.Params do
          optional(:in).hash do
            optional(:min).filled { str? | int? | float? }
            optional(:max).filled { str? | int? | float? }
            optional(:equals).filled { str? | int? | float? }
            optional(:like).filled { str? }
            optional(:bool).filled { bool? }
          end
          optional(:notIn).hash do
            optional(:min).filled { str? | int? | float? }
            optional(:max).filled { str? | int? | float? }
            optional(:equals).filled { str? | int? | float? }
            optional(:like).filled { str? }
            optional(:bool).filled { bool? }
          end
        end

        # filter[attribute] entries for the schedule and timestamp attributes in
        # ApiService::API_RELATIVE_DATE_ATTRIBUTES, which take relative bounds. Every other attribute
        # stays on ATTRIBUTE_FILTER, the advanced attributes of type date and dct:deleted included - see
        # ApiService::FilterValidation#validate_api_wrapped_filters for the routing.
        DATE_ATTRIBUTE_FILTER = Dry::Schema.Params do
          optional(:in).hash(DATE_BOUNDS)
          optional(:notIn).hash(DATE_BOUNDS)
        end

        SCHEDULE_FILTER = Dry::Schema.Params do
          optional(:in).hash(DATE_BOUNDS)
          optional(:all).hash do
            optional(:in).hash(DATE_BOUNDS)
          end
        end

        IN_UUID_OR_NULL_ARRAY_FILTER = Dry::Schema.Params do
          optional(:in).filled(:array).each(:uuid_or_null_string_or_list?)
          optional(:notIn).filled(:array).each(:uuid_or_null_string_or_list?)
        end

        IN_UUID_ARRAY_FILTER = Dry::Schema.Params do
          optional(:in).filled(:array).each(:uuid_or_list_of_uuid?)
          optional(:notIn).filled(:array).each(:uuid_or_list_of_uuid?)
        end

        IN_ARRAY_FILTER = Dry::Schema.Params do
          optional(:in).filled(:array).each(:string)
          optional(:notIn).filled(:array).each(:string)
        end

        # Filters contents by their duplicate candidates: whether any exist at all, and optionally by
        # score range and detection method. Maps onto Filter::Common::DuplicateCandidate.
        DUPLICATE_CANDIDATE_FILTER = Dry::Schema.Params do
          optional(:exists).filled(:bool)
          optional(:minScore).filled(:float)
          optional(:maxScore).filled(:float)
          optional(:method).filled(:string)
        end

        IDENTIFIER_CONDITION = Dry::Schema.Params do
          optional(:in).hash do
            optional(:equals).filled { str? | int? }
            optional(:like).filled(:string)
          end
        end

        # Filters contents by one entry of their rendered +identifier+, see Filter::Common::External#identifier.
        # There is no +notIn+: negating one field of a single entry reads as "an id other than X" as
        # well as "no id X".
        IDENTIFIER_FILTER = Dry::Schema.Params do
          optional(:value).hash(IDENTIFIER_CONDITION)
          optional(:propertyID).hash(IDENTIFIER_CONDITION)
          optional(:primary).filled(:bool)
        end

        # similarTo: the semantic neighbourhood of a content or of a freetext term (#49844).
        # Exactly one source is meaningful; `thing` wins when both are given, because it costs no
        # provider request. `externalSystem` names the vector space (id, identifier or name); without
        # it a term is embedded in the text space and a content compared in the space configured for
        # it (EmbeddingSimilarity::SourceResolution#resolve_source). Maps onto Filter::Common::Embedding.
        SIMILAR_TO_FILTER = Dry::Schema.Params do
          optional(:thing).filled(:uuid?)
          optional(:query).filled(:string)
          optional(:externalSystem).filled(:string)
          optional(:maxDistance).filled(:float)
        end

        FULLTEXT_SEARCH_FILTER = Dry::Schema.Params do
          optional(:value).filled(:string)
          optional(:fields).filled(:api_fulltext_fields_string?)
        end

        FILTER = Dry::Schema.Params do
          optional(:contentId).hash(IN_ARRAY_FILTER)
          optional(:endpointId).hash(IN_ARRAY_FILTER)
          optional(:filterId).hash(IN_ARRAY_FILTER)
          optional(:watchListId).hash(IN_ARRAY_FILTER)
          optional(:classificationTreeId).hash(IN_ARRAY_FILTER)
          optional(:search).value { str? | hash(FULLTEXT_SEARCH_FILTER) }
          optional(:q).value { str? | hash(FULLTEXT_SEARCH_FILTER) }
          optional(:classifications).hash do
            optional(:in).hash(CLASSIFICATIONS_FILTER)
            optional(:notIn).hash(CLASSIFICATIONS_FILTER)
          end
          optional(:'dc:classification').hash do
            optional(:in).hash(CLASSIFICATIONS_FILTER)
            optional(:notIn).hash(CLASSIFICATIONS_FILTER)
          end
          optional(:geo).hash do
            optional(:in).hash(GEO_FILTER)
            optional(:notIn).hash(GEO_FILTER)
            optional(:withGeometry).filled(:bool)
          end
          optional(:creator).hash do
            optional(:in).filled(:array).each(:uuid_or_list_of_uuid?)
            optional(:notIn).filled(:array).each(:uuid_or_list_of_uuid?)
          end
          optional(:externalSystem).hash(IN_ARRAY_FILTER)
          optional(:identifier).hash(IDENTIFIER_FILTER)
          optional(:duplicateCandidates).hash(DUPLICATE_CANDIDATE_FILTER)
          optional(:similarTo).hash(SIMILAR_TO_FILTER)
          optional(:'dct:deleted').hash(ATTRIBUTE_FILTER)
          optional(:slug).hash(ATTRIBUTE_FILTER)
          optional(:'skos:broader').hash(IN_UUID_OR_NULL_ARRAY_FILTER)
          optional(:'skos:ancestors').hash(IN_UUID_ARRAY_FILTER)
          optional(:schedule).hash(SCHEDULE_FILTER)
        end

        # Filter that constrains which concepts (classification aliases) are returned, as opposed to
        # +FILTER+ which filters contents. Only the attribute, hierarchy (skos:*) and full-text filters
        # apply to concepts — the content filters (classifications, geo, creator, …) are intentionally
        # excluded so the contract rejects them per action. +dct:modified+/+dct:created+ are validated
        # via the +attribute+ wrapper against +DATE_ATTRIBUTE_FILTER+ (see
        # +ApiService::FilterValidation#validate_api_wrapped_filters+).
        CONCEPT_FILTER = Dry::Schema.Params do
          optional(:search).value { str? | hash(FULLTEXT_SEARCH_FILTER) }
          optional(:q).value { str? | hash(FULLTEXT_SEARCH_FILTER) }
          optional(:'dct:deleted').hash(ATTRIBUTE_FILTER)
          optional(:'skos:broader').hash(IN_UUID_OR_NULL_ARRAY_FILTER)
          optional(:'skos:ancestors').hash(IN_UUID_ARRAY_FILTER)
        end

        # Filter for concept schemes (classification tree labels). Like +CONCEPT_FILTER+ but without the
        # hierarchy filters (skos:broader/skos:ancestors), which only make sense for concepts, not schemes.
        CONCEPT_SCHEME_FILTER = Dry::Schema.Params do
          optional(:search).value { str? | hash(FULLTEXT_SEARCH_FILTER) }
          optional(:q).value { str? | hash(FULLTEXT_SEARCH_FILTER) }
          optional(:'dct:deleted').hash(ATTRIBUTE_FILTER)
        end

        # Filter for the facets +conceptFilter+. Like +CONCEPT_FILTER+ but without +dct:deleted+: the facet
        # count query runs on +Concept+, whose paranoid +default_scope+ excludes deleted concepts,
        # so a +dct:deleted+ +conceptFilter+ could never surface them (it would be a silent no-op). Rejecting
        # it here is honest; the concept endpoints keep +dct:deleted+ via +CONCEPT_FILTER+. See Redmine #43008.
        FACET_CONCEPT_FILTER = Dry::Schema.Params do
          optional(:search).value { str? | hash(FULLTEXT_SEARCH_FILTER) }
          optional(:q).value { str? | hash(FULLTEXT_SEARCH_FILTER) }
          optional(:'skos:broader').hash(IN_UUID_OR_NULL_ARRAY_FILTER)
          optional(:'skos:ancestors').hash(IN_UUID_ARRAY_FILTER)
        end

        TRANSLATE = Dry::Schema.Params do
          optional(:source_locale).filled(:string)
          required(:target_locale).filled(:string)
          required(:text).filled(:string)
        end
      end
    end
  end
end
