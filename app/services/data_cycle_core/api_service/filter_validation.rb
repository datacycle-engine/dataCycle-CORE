# frozen_string_literal: true

module DataCycleCore
  module ApiService
    # Validates the request parameters of the v4 endpoints before any filter is applied: this module
    # walks the nested levels of the filter params, and the endpoint's params contract checks the rest.
    # The errors are collected, so one 400 names every wrong parameter by its full path, e.g.
    # filter[graph][image][foo]. Mixed into ApiService, so parameter_path still resolves.
    module FilterValidation
      API_SKIP_ATTRIBUTE_VALIDATION = [:graph, :linked, :attribute].freeze
      API_VALIDATE_ATTRIBUTES = [:'dct:deleted', :slug, :'skos:broader', :'skos:ancestors'].freeze

      FORBIDDEN_PARENTS = {
        attribute: [:attribute]
      }.freeze

      # Nothing constrains the shape of a request parameter, so a client can send filter[attribute]=x
      # where a hash of nested filters is expected. Each level therefore reports a wrong shape as an
      # invalid_parameter error instead of assuming the value can be walked.
      def validate_api_filters(filters, key_path = [:filter], validator = DataCycleCore::MasterData::Contracts::ApiFilterContract.new)
        return invalid_parameter_errors(parameter_path(key_path), 'must be a hash') unless filters.is_a?(Hash)

        validation_errors = []

        API_SKIP_ATTRIBUTE_VALIDATION.each do |f|
          next if filters[f].blank?

          if FORBIDDEN_PARENTS.key?(f) && key_path&.intersect?(FORBIDDEN_PARENTS[f])
            raise DataCycleCore::Error::Api::BadRequestError.new(
              nested_linked_errors(filters, key_path)
            ), 'API Bad Request Error'
          end

          validation_errors.concat(validate_api_wrapped_filters(filters.delete(f), f, key_path, validator))
        end

        filter_list_keys(key_path, validator).each do |list_key|
          validation_errors.concat(validate_api_filter_list(filters.delete(list_key), list_key, key_path, validator)) if filters.key?(list_key)
        end
        validation_errors.concat(reject_dotted_keys!(filters, key_path))

        validation = validator.call(filters)
        validation_errors.concat(api_errors(validation.errors, key_path)) if validation.errors.to_h.present?
        validation_errors
      end

      # +graph+/+linked+/+attribute+ wrap a hash of nested filters keyed by relation or attribute name.
      # No filter contract declares these wrappers, so this recursion is the only validation they get.
      #
      # A date attribute gets its own contract because its bounds may be relative hashes, which the
      # shared ATTRIBUTE_FILTER must keep rejecting for numeric attributes: their filter would call
      # Hash#to_f and answer with a 500 instead of this 400.
      def validate_api_wrapped_filters(filters, wrapper_key, key_path, validator)
        return invalid_parameter_errors(parameter_path(key_path + [wrapper_key]), 'must be a hash') unless filters.is_a?(Hash)

        filters.flat_map do |key, filter|
          new_filter = API_VALIDATE_ATTRIBUTES.include?(key) ? { key => filter } : filter
          new_key_path = API_VALIDATE_ATTRIBUTES.include?(key) ? key_path : key_path + [wrapper_key, key]
          new_validator = wrapper_key == :attribute && API_RELATIVE_DATE_ATTRIBUTES.include?(key) ? DataCycleCore::MasterData::Contracts::ApiDateAttributeFilterContract.new : validator

          validate_api_filters(new_filter, new_key_path, new_validator)
        end
      end

      # +union+ and +intersection+ take an array of complete filters, which may be empty: a client that
      # builds the list from user choices sends [] when nothing is chosen. A hash there would recurse
      # over its [key, value] pairs and report the shape error at filter[union][0], naming an index the
      # request never sent - so it is rejected as a whole.
      def validate_api_filter_list(filters, list_key, key_path, validator)
        return invalid_parameter_errors(parameter_path(key_path + [list_key]), 'must be an array') unless filters.is_a?(::Array)

        filters.flat_map.with_index do |filter, index|
          validate_api_filters(filter, key_path + [list_key, index], validator)
        end
      end

      # dry-schema's validate_keys compares dot-joined key paths, so the literal key of
      # filter[classifications.in.withSubtree] would pass as filter[classifications][in][withSubtree] and
      # reach the filter appliers unvalidated. The keys are removed as well, or the contract would report
      # filter[foo.bar] a second time, as filter[foo][bar].
      def reject_dotted_keys!(filters, key_path)
        filters.keys.flat_map do |key|
          if key.to_s.include?(Dry::Schema::DOT)
            filters.delete(key)
            next invalid_parameter_errors(parameter_path(key_path + [key]), 'is not allowed')
          end

          filters[key].is_a?(Hash) ? reject_dotted_keys!(filters[key], key_path + [key]) : []
        end
      end

      # Validates the request's parameters and raises one BadRequestError that lists every invalid one.
      #
      # @param unpermitted_params [Hash] the request's parameters
      # @param exceptions [Array<String, Symbol>] parameters left out of the validation
      # @param validate_params_contract [Class, nil] the contract for everything but the filter params,
      #   ApiContract when nil
      def validate_api_params(unpermitted_params, exceptions = [], validate_params_contract = nil)
        validation_params = unpermitted_params&.deep_symbolize_keys&.except(*exceptions.map(&:to_sym))
        validation_errors = validate_api_filter_params(validation_params)

        validator = validate_params_contract&.new || DataCycleCore::MasterData::Contracts::ApiContract.new
        validation = validator.call(validation_params)
        validation_errors.concat(api_errors(validation.errors)) if validation.errors.to_h.present?

        raise DataCycleCore::Error::Api::BadRequestError.new(validation_errors), 'API Bad Request Error' if validation_errors.present?
      end

      # Validates the filter params, deleting them from +validation_params+ so the remaining keys are left for
      # the params contract, and returns the collected errors. Override to route several filter keys to
      # per-action contracts (see +Api::V4::ClassificationTreesController+).
      def validate_api_filter_params(validation_params)
        return [] if validation_params&.dig(:filter).blank?

        validate_api_filters(validation_params.delete(:filter))
      end

      private

      # The keys at +key_path+ that list complete content filters. The contract rejects a list key left
      # out here as unknown, which covers union within union, anything below filter[attribute], whose
      # operators take no filter list (a date attribute would answer 500), and the concept filters,
      # whose endpoints apply neither list.
      def filter_list_keys(key_path, validator)
        return [] if key_path.include?(:attribute) || !validator.is_a?(DataCycleCore::MasterData::Contracts::ApiFilterContract)

        key_path.include?(:union) ? [:intersection] : [:union, :intersection]
      end

      def api_errors(errors, key_path = [])
        errors.map do |error|
          error_path = error.path.is_a?(::String) ? error.path.split('.') : error.path
          error_path.prepend(*key_path) if key_path.present?

          {
            parameter_path: parameter_path(error_path),
            type: error.path.is_a?(::String) ? 'unknown_parameter' : 'invalid_parameter',
            detail: error.to_s
          }
        end
      end

      def nested_linked_errors(filter, key_path)
        param_path = parameter_path(key_path)

        while filter.is_a?(Hash) && filter.any?
          key = filter.keys.first
          param_path << "[#{key}]"
          filter = filter[key]
        end

        invalid_parameter_errors(param_path, 'is not allowed')
      end

      def invalid_parameter_errors(path, detail)
        [{
          parameter_path: path,
          type: 'invalid_parameter',
          detail: detail
        }]
      end
    end
  end
end
