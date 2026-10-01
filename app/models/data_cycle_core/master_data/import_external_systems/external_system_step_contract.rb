# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module ImportExternalSystems
      # Validates config steps, with access to all step definitions.
      class ExternalSystemStepContract < DataCycleCore::MasterData::Contracts::GeneralContract
        attr_accessor :steps

        schema do
          required(:sorting) { int? & gt?(0) }
          optional(:source_type).filled(:str?)
          optional(:read_type) { str? | (array? & each { str? }) }
          optional(:endpoint).filled(:ruby_class?)
          optional(:endpoint_method).filled(:str?)
          optional(:import_strategy).filled(:ruby_module?)
          optional(:download_strategy).filled(:ruby_module?)
          optional(:bulk_touch) { bool? }
          optional(:bulk_mark_deleted) { bool? }
          optional(:logging_strategy).filled(:str?)
          optional(:position).maybe(:hash)
          optional(:tree_label) { str? | (array? & each { str? }) }
          optional(:template_name) { str? | (array? & each { str? }) }
          optional(:linked_template_name) { str? | (array? & each { str? }) }
          optional(:tag_id_path) { str? }
          optional(:tag_name_path) { str? }
          optional(:external_id_prefix).filled(:str?)
          # [#50666] Step priority claimed on everything this step writes (0 = highest). Capped at the
          # default a step without one runs at: above it, an item written by a defaulted step -- which
          # stores no claim at all -- would be clobberable by this lower-priority step. See
          # DumpKeyPolicy::DEFAULT_STEP_PRIORITY for why the cap sits here and not in a default
          # stamped into every dump. int? also catches a quoted `priority: "0"`, which the runtime
          # can only fall back on, not honour.
          optional(:priority) { int? & gteq?(0) & lteq?(DataCycleCore::Generic::Common::Extensions::DumpKeyPolicy::DEFAULT_STEP_PRIORITY) }
          optional(:transformations) { hash? }
          optional(:locales).each { str? & included_in?(I18n.available_locales.map(&:to_s)) }
          optional(:data_id_transformation).hash do
            required(:module) { str? }
            required(:method) { str? }
          end
          optional(:contained_in_place).each { str? }
          optional(:main_content).filled(:hash) do
            required(:template).filled(:str?)
            required(:transformation).filled(:str?)
            optional(:primary_system_priority).filled do
              array? | hash do
                required(:module)
                required(:method)
              end
            end
          end

          optional(:nested_contents).filled(:array?).each do
            hash do
              required(:template).filled(:str?)
              required(:transformation).filled(:str?)
              optional(:json_path).filled(:nested_json_path?) # must not start with $.., as this would be too unspecific for feratel Deskline
              optional(:primary_system_priority).filled do
                array? | hash do
                  required(:module)
                  required(:method)
                end
              end
            end
          end
        end

        rule(:logging_strategy).validate(:dc_logging_strategy)
        rule(:template_name).validate(:dc_template_names)
        rule(:linked_template_name).validate(:dc_template_names)
        rule(:data_id_transformation).validate(:ruby_module_and_method)
        rule(:download_strategy).validate(:touch_step_required)
        rule(:endpoint).validate(:endpoint_method_exists)

        rule(:bulk_mark_deleted) do
          key.failure('bulk_touch: true must be set on the same step to prevent deleting all items') if value && !values[:bulk_touch]
        end
        rule('main_content.primary_system_priority').validate(:ruby_module_and_method)
        # rule('nested_contents[].primary_system_priority').each(&:ruby_module_and_method) # not supported yet

        rule do
          base.failure(:strategy_required) unless values.key?(:import_strategy) || values.key?(:download_strategy)
        end

        rule(:position) do
          next unless value.is_a?(Hash)

          after_key = value[:after]&.to_s
          before_key = value[:before]&.to_s

          if value.key?(:after) && value.key?(:before)
            key.failure("position must be either 'before' or 'after', not both!")
            next
          end

          if value.key?(:after) && (steps || {}).keys.map(&:to_s).exclude?(after_key)
            key.failure("attribute '#{after_key}' missing for position: { after: #{after_key} }")
            next
          end

          if value.key?(:before) && (steps || {}).keys.map(&:to_s).exclude?(before_key)
            key.failure("attribute '#{before_key}' missing for position: { before: #{before_key} }")
            next
          end

          key.failure('position cycle detected') if position_cycle?
        end

        private

        def position_cycle?
          return false if steps.blank?

          visiting = {}
          visited = {}

          visit = lambda do |key|
            return false if visited[key]
            return true if visiting[key]

            visiting[key] = true
            position = steps.dig(key, :position) || {}
            after_key = position[:after]&.to_s
            before_key = position[:before]&.to_s

            if position.key?(:after) && steps.key?(after_key&.to_sym)
              return true if visit.call(after_key.to_sym)
            elsif position.key?(:before) && steps.key?(before_key&.to_sym)
              return true if visit.call(before_key.to_sym)
            end

            visiting.delete(key)
            visited[key] = true
            false
          end

          steps.keys.any? { |key| visit.call(key) }
        end
      end
    end
  end
end
