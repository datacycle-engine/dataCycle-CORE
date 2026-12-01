# frozen_string_literal: true

module DataCycleCore
  module StoredFilterExtensions
    module FilterParamsHashParser
      extend ActiveSupport::Concern

      delegate :param_from_definition, to: 'DataCycleCore::Type::StoredFilter::Parameters'

      # A definition - a template's, or a request's like the object browser's and the map editor's -
      # may not name a similar_to filter, not even in a union's branch: it would read the vector of a
      # content nobody checked the caller may see (StoredFilterExtensions::SimilaritySources).
      def parameters_from_hash(params_array)
        return self if params_array.blank?

        self.parameters = self.class.map_similarity_filters(params_array.map { |filter| param_from_definition(filter) }) { nil }

        self
      end

      def apply_user_filter(user, options = nil, filter_reset = false)
        return self if user.nil?

        refuse_hidden_similarity_sources!(user, options, filter_reset:)

        filter_options = { scope: 'backend' }
        filter_options.merge!(options) { |_k, v1, v2| v2.presence || v1 } if options.present?
        filter_options[:scope] = Array.wrap(filter_options[:scope])
        filter_options[:scope] = filter_options[:scope].flat_map { |v| [v, "#{v}_reset"] } if filter_reset

        self.parameters ||= []
        applicable_filters = user_filters_from_hash(user, filter_options)
        parameters.each { |f| f['c'] = 'a' if f['c'].in?(['u', 'uf']) && applicable_filters.none? { |af| stands_in_for?(f, af) } }

        self.parameters = user.default_filter(parameters, filter_options) # keep for backwards compatibility

        # Collect resolved user filters into the non-persisted `user_filter_parameters`, not `parameters`,
        # so the query cache stays usable (see StoredFilter#user_filter_parameters).
        self.user_filter_parameters = []
        applicable_filters.each { |f| apply_specific_user_filter(f) }

        self
      end

      private

      # Collect a resolved user filter, skipping it when an equal filter (ignoring context `c`) is already
      # collected or a base parameter stands in for it (#stands_in_for?). Context is ignored because both the
      # query cache and the live path apply base parameters regardless of `c` (the cache is rebuilt via
      # `apply_single_filter!`, which ignores it), so such a base parameter already enforces it. `parameters`
      # is left untouched.
      def apply_specific_user_filter(filter)
        return if user_filter_parameters.any? { |f| filter_equal?(f, filter, consider_context: false) }
        return if parameters.any? { |f| stands_in_for?(f, filter) }

        user_filter_parameters.push(filter)
      end

      # Whether a base parameter - the dashboard's search form posts every user filter back with all its
      # keys - stands in for a user filter, which is then not applied a second time. Only a copy that runs
      # the same query does: a copy of a forced filter ('uf') with `m` 'e' would run `not_content_ids` in
      # place of `content_ids`, or `not_union`, which no query answers, and the forced filter would vanish.
      # A plain user filter ('u') is the exception, a default the user may turn around in its row, so a
      # copy with another `m` stands in for it all the same.
      def stands_in_for?(parameter, user_filter)
        parameter = parameter.merge('m' => user_filter['m']) if user_filter['c'] == 'u'

        filter_equal?(parameter, user_filter, consider_context: false)
      end

      def user_filters_from_hash(user, filter_options)
        user_filters = []

        DataCycleCore.user_filters&.each_value do |f|
          next if f.blank?
          next unless Array.wrap(f['scope']).intersect?(filter_options[:scope])
          next if filter_options[:forced_only] && !f['force']
          next if Array.wrap(f['segments']).none? { |s| s['name'].safe_constantize.new(*Array.wrap(s['parameters'])).include?(user) }

          next if filter_options[:scope].intersect?(['object_browser', 'object_browser_embedded']) && !relevant_for_object_browser?(f, filter_options)

          user_filters.concat(Array.wrap(f['stored_filter']).map { |s| param_from_definition(s, f['force'] ? 'uf' : 'u', user) })
        end

        user_filters
      end

      # `content` may be a list: the embedded whose attribute is browsed and the content carrying it.
      # The restriction applies once either owns the attribute under a listed template, so `Event: image`
      # keeps covering the image inside a SubEvent (see ObjectBrowserTest).
      def relevant_for_object_browser?(filter, options)
        return true if filter['object_browser_restriction'].blank?

        Array.wrap(options[:content]).any? do |content|
          template_names = content.relevant_template_names
          attribute_names = content.relevant_property_names(options[:attribute_key])

          filter['object_browser_restriction'].to_h.any? do |k, v|
            template_names.include?(k) && attribute_names.intersect?(Array.wrap(v))
          end
        end
      end
    end
  end
end
