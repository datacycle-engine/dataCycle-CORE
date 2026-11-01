# frozen_string_literal: true

module DataCycleCore
  module Type
    module StoredFilter
      class Parameters < ActiveRecord::ConnectionAdapters::PostgreSQL::OID::Jsonb
        FILTER_PREFIX = {
          'e' => 'not_',
          'g' => 'greater_',
          'l' => 'lower_',
          's' => 'like_',
          'u' => 'not_like_',
          'b' => 'not_exists_',
          'p' => 'exists_'
        }.freeze

        delegate :param_from_definition, to: :class

        def cast(value)
          return super if value.blank?

          super(Array.wrap(value).map { |filter| param_from_definition(filter) })
        end

        def self.param_from_definition(definition, type = 'a', user = nil)
          return if definition.blank?

          filter = definition.to_h.deep_stringify_keys

          return filter if filter.key?('t')

          filter.each_with_object({}) do |(k, v), hash|
            hash['t'], hash['m'] = filter_method_from_prefix(k)
            hash['v'] = v
            hash['c'] = type
            hash['n'] = hash['t'].capitalize

            custom_param_transformation(hash, user)
          end
        end

        # The query method a filter parameter runs: its type `t`, prefixed by its method `m` -
        # `{ 't' => 'content_ids', 'm' => 'e' }` runs `not_content_ids`.
        #
        # @param filter [Hash] a filter parameter
        # @return [String]
        def self.query_method(filter)
          "#{FILTER_PREFIX[filter['m']]}#{filter['t']}"
        end

        def self.custom_param_transformation(hash, user)
          send("transform_#{hash['t']}", hash, user) if respond_to?("transform_#{hash['t']}")

          transform_placeholders(hash, user)
        end

        def self.transform_union(hash, user)
          hash['n'] = hash.dig('v', 'name') if hash['v'].is_a?(::Hash) && hash.dig('v', 'name').present?
          hash['v'] = Array.wrap(hash['v'].is_a?(::Hash) ? hash.dig('v', 'stored_filter') : hash['v'])
            .map { |s| param_from_definition(s, hash['c'], user) }
        end

        # A union's value holds one branch per element - a filter, or a list of filters - and a request
        # may hand either list in as a Hash by index ({ '0' => {...} }), whose elements are its values.
        # Anything else is no branch and is skipped, an empty filter or list as well: a dashboard request
        # carrying `f[...][v]=Union_filter_ids` would otherwise raise wherever the string is read as a
        # filter, and `{}` wherever the cast turns it into nil. Every reader of a union's value asks this
        # method, so the query and the comparison with a forced user filter agree on what the union holds.
        #
        # @param value [Object] a union filter's `v`
        # @return [Array<Hash, Array<Hash>>] its branches
        def self.union_branches(value)
          branches = value.is_a?(::Hash) ? value.values : Array.wrap(value)

          branches.filter_map do |branch|
            branch = branch.values if branch.is_a?(::Hash) && branch.keys.all?(/\A\d+\z/)
            branch if Array.wrap(branch).then { |filters| filters.present? && filters.all? { |filter| filter.is_a?(::Hash) && filter.present? } }
          end
        end

        def self.transform_with_classification_aliases_and_treename(hash, _user)
          raise StandardError, 'Missing data definition: treeLabel' if hash.dig('v', 'treeLabel').blank?
          raise StandardError, 'Missing data definition: aliases' if hash.dig('v', 'aliases').blank?

          hash['t'] = 'concept_ids'
          hash['n'] = hash.dig('v', 'treeLabel')
          hash['v'] = DataCycleCore::Concept
            .for_tree(hash.dig('v', 'treeLabel'))
            .with_internal_name(hash.dig('v', 'aliases')).pluck(:id)
        end

        def self.filter_method_from_prefix(filter_type)
          f_method, f_prefix = FILTER_PREFIX.to_a.reverse.find { |_, prefix| filter_type.starts_with?(prefix) }

          return filter_type.delete_prefix(f_prefix.to_s), f_method || 'i'
        end

        def self.transform_external_source(hash, _user)
          hash['t'] = 'external_system'
          hash['n'] = hash['t'].capitalize
          hash['q'] = 'import'
        end

        def self.transform_external_system(hash, _user)
          hash['v'], hash['q'] = hash['v'].values_at('value', 'type') if hash['v'].is_a?(::Hash)
          hash['n'] = hash['t'].capitalize
          hash['q'] ||= 'import'
        end

        def self.transform_user_group_classifications(hash, user)
          hash['v'] = user&.id
        end

        def self.transform_creator(hash, _user)
          hash['t'] = 'user'
          hash['n'] = 'creator'
          hash['q'] = 'creator'
        end

        def self.transform_with_user_group_classifications_for_treename(hash, user)
          raise StandardError, 'Missing data definition: treeLabel' if hash['v'].blank?

          relation = DataCycleCore::Feature::UserGroupClassification.attribute_relations.find { |_k, v| v['tree_label'] == hash['v'] }&.first
          raise StandardError, "relation not found for UserGroup and treelabel (#{hash['v']})" if relation.blank?

          hash['t'] = 'concept_ids'
          hash['n'] = hash['v']
          hash['v'] = user&.user_groups&.send(relation)&.pluck(:id)
        end

        def self.transform_graph_filter(hash, _user)
          hash['n'] = hash.dig('v', 'query')
          hash['q'] = hash.dig('v', 'name')
          hash['v'] = hash.dig('v', 'value')
        end

        def self.transform_placeholders(hash, user)
          if hash['v'].is_a?(::Array) && hash['v'].include?('current_user')
            hash['v'] = hash['v'].map { |v| v == 'current_user' ? user&.id : v }
          elsif hash['v'].is_a?(::String) && hash['v'] == 'current_user'
            hash['v'] = user&.id
          end
        end
      end
    end
  end
end
