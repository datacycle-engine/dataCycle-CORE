# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module ImportExternalSystems
      # Merges each external system config over the one it `extends:`, deferring it until that base is processed.
      module ExtendsResolution
        def extend_external_systems!(raw_systems, extended_systems, errors)
          queue = raw_systems.dup
          skipped_abstract_systems = {}
          # Systems deferred since the last one was processed or dropped, including the ones requeued
          # behind them, which are never shifted while they wait. Readiness only changes when the
          # pending set does, so once every system still pending is in here, none of them can ever
          # become ready -- report instead of spinning.
          deferred = Set.new.compare_by_identity

          while queue.present?
            external_system = queue.shift
            data = external_system[:data]

            unless external_system_dependencies_ready?(data, extended_systems, queue)
              deferred.add(external_system)

              if queue.all? { |s| deferred.include?(s) }
                report_unresolvable_extends!(data, skipped_abstract_systems, errors)
                deferred.clear
                next
              end

              # The systems sharing this identifier follow it to the back in load order, so the later
              # one still wins - none of them can be processed before it.
              additional_systems = queue.extract! { |s| s[:data]['identifier'] == data['identifier'] }
              deferred.merge(additional_systems)
              queue.push(external_system, *additional_systems)
              next
            end

            deferred.clear

            if data.key?('extends')
              begin
                data = merge_base_external_system(data: data, extended_systems: extended_systems)
              rescue StandardError => e
                if data['abstract']
                  # Abstract system with missing base - silently skip if never extended
                  skipped_abstract_systems[data['identifier']] = { reason: e.message, extends: data['extends'] }
                else
                  # Non-abstract system with missing base - error
                  extends_id = data['extends']
                  if skipped_abstract_systems.key?(extends_id)
                    # The base system was an abstract system that was skipped
                    skipped_info = skipped_abstract_systems[extends_id]
                    errors.push("#{data['name'] || data['identifier']} => Cannot extend '#{extends_id}' (abstract system was skipped: #{skipped_info[:reason]})")
                  else
                    errors.push("#{data['name'] || data['identifier']} => #{e.message}")
                  end
                end

                next
              end
            end

            external_system[:data] = data
            append_extended_system!(external_system: external_system, extended_systems: extended_systems)
          end
        rescue StandardError => e
          errors.push("#{data['name'] || data['identifier']} => extends processing error (#{e.message})")
        end

        def report_unresolvable_extends!(data, skipped_abstract_systems, errors)
          message = "Base external system missing for #{data['extends']} (circular or unresolvable extends)"

          if data['abstract']
            skipped_abstract_systems[data['identifier']] = { reason: message, extends: data['extends'] }
          else
            errors.push("#{data['name'] || data['identifier']} => #{message}")
          end
        end

        def external_system_dependencies_ready?(data, extended_systems, queue)
          return true unless data.key?('extends')

          extends_identifier = data['extends']

          return true if base_system_already_processed?(extends_identifier, extended_systems)
          # a system extending its own identifier extends the one loaded before it, never a later one
          return true if extends_identifier == data['identifier']

          !base_system_present_in_queue?(extends_identifier, queue)
        end

        def base_system_already_processed?(identifier, extended_systems)
          extended_systems.any? { |s| s[:data]['identifier'] == identifier }
        end

        def base_system_present_in_queue?(identifier, queue)
          queue.any? do |s|
            s[:data]['identifier'] == identifier &&
              (s[:data]['extends'].blank? || s[:data]['extends'] != identifier)
          end
        end

        def merge_base_external_system(data:, extended_systems:)
          extends_identifier = data['extends']
          base_system = extended_systems.find { |s| s[:data]['identifier'] == extends_identifier }

          if base_system.blank?
            hint = " (a system extending its own identifier needs a #{extends_identifier} config loaded before it)" if extends_identifier == data['identifier']
            raise "Base external system missing for #{extends_identifier}#{hint}"
          end

          base_system[:data].deep_dup.except('abstract').deep_merge(data.except('extends'))
        end

        def append_extended_system!(external_system:, extended_systems:)
          data = external_system[:data]
          identifier = data['identifier']

          if (duplicate = extended_systems.find { |s| s[:data]['identifier'] == identifier })
            duplicate[:file_name] = external_system[:file_name]
            duplicate[:data] = external_system[:data]
          else
            extended_systems.push(external_system)
          end
        end
      end
    end
  end
end
