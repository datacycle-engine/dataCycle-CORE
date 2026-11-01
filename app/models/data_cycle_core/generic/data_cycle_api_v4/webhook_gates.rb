# frozen_string_literal: true

module DataCycleCore
  module Generic
    module DataCycleApiV4
      # What a push may name and touch. Mixed into Webhook, whose @errors, @warnings and @status
      # carry each refusal.
      module WebhookGates
        private

        # The template an incoming @type names. The docs tell integrators to take @type from the
        # APIv4 output, and that output publishes a content under its schema.api.type where it has
        # one - an AdditionalInformation is rendered as "dcls:Ergänzende Information" - so matching
        # the template_name alone left every such template unpushable under the name it is
        # published as.
        #
        # Where the alias is also a template's own name - VTG has an empty legacy "POI" next to
        # TouristAttraction, which publishes as "dcls:POI" - the one this system may write wins:
        # its allowed lists are the whole vocabulary a push can mean. Where it may write both, the
        # template the @type names outright wins over the one merely published as it: ProtectedArea
        # publishes "dcls:Örtlichkeit", but a push of "dcls:Örtlichkeit" means Örtlichkeit.
        #
        # @return [String] a template name, or the @type without its dcls: prefix when no template
        #   publishes it - Thing.new then raises on it and the caller reports 'invalid @type'
        def template_name_for(api_type, external_system)
          template_name = api_type.delete_prefix('dcls:')
          candidates = DataCycleCore::ThingTemplate.template_names_for_api_type(api_type)
          return template_name if candidates.blank?
          return candidates.first if candidates.one?

          allowed = allowed_template_names(external_system)
          candidates.min_by { |name| [allowed.include?(name) ? 0 : 1, name == template_name ? 0 : 1] }
        end

        # The templates a push may name at all. allowed_templates alone gates creating one; naming a
        # template only to link or update it needs allowed_linked_templates as well.
        def allowed_template_names(external_system)
          Array.wrap(external_system.default_options&.dig('allowed_linked_templates')) +
            Array.wrap(external_system.default_options&.dig('allowed_templates'))
        end

        def allowed_to_create_or_update?(content, data, template, external_system, current_user, path, template_name)
          # A payload of nothing but @type and @id links an existing thing rather than writing it, so
          # none of the write gates below apply - the allowed templates least of all, since the thing
          # being linked was created under whatever template it already has.
          if data.except('@type', '@id').blank?
            return true if content.present?

            message = "thing with id #{data['@id']} not found"
            if path.blank?
              @status = :not_found
              @errors.push({ message:, path: })
            else
              @warnings.push({ message:, path: })
            end
            return false
          end

          if allowed_template_names(external_system).exclude?(template_name)
            @errors.push({ message: 'forbidden @type', path: })
            @status = :forbidden
            return false
          end

          if content.nil?
            if Array.wrap(external_system.default_options&.dig('allowed_templates')).exclude?(template_name)
              @errors.push({ message: 'readonly @type: not allowed to create', path: })
              @status = :forbidden
              return false
            end

            unless template.embedded? || current_user.can?(:create, template, 'all') || current_user.can?(:create, template, 'push_api')
              @errors.push({ message: "not allowed to create content with template '#{template_name}'", path: })
              @status = :forbidden
              return false
            end
          elsif !template.embedded? && !current_user.can?(:update, content) && !current_user.can?(:update, content, 'push_api')
            @errors.push({ message: 'not allowed to update content', path: })
            @status = :forbidden
            return false
          end

          true
        end

        def allowed_as_main_thing?(template, path)
          if template.embedded?
            @errors.push({ message: 'embedded may not be created directly', path: })
            @status = :forbidden
            return false
          end
          true
        end

        def allowed_to_update_from?(content, external_system, path)
          if external_system.id != content.external_source_id
            @errors.push({ message: 'not allowed to update things from a different (external) system', path: })
            @status = :forbidden
            return false
          end
          true
        end

        def allowed_to_delete?(content, external_system, current_user, external_id)
          if content.nil?
            @errors.push({ message: "content with @id '#{external_id}' not found" })
            @status = :not_found
            return false
          end

          if content.embedded?
            @errors.push({ message: 'embedded content cannot be deleted directly' })
            @status = :forbidden
            return false
          end

          unless current_user.id == content.created_by || current_user.can?(:destroy, content)
            @errors.push({ message: 'not allowed to delete content' })
            @status = :forbidden
            return false
          end

          if external_system.id != content.external_source_id
            @errors.push({ message: 'cannot delete things from a different (external) system' })
            @status = :forbidden
            return false
          end

          if external_system.default_options&.dig('allowed_templates')&.exclude?(content.thing_template.template_name)
            @errors.push({ message: 'not allowed to delete this content with this template' })
            @status = :forbidden
            return false
          end
          true
        end

        def allowed_to_demote?(content, external_system, current_user, external_id)
          if content.nil?
            @errors.push({ message: "content with @id '#{external_id}' not found" })
            @status = :not_found
            return false
          end

          unless current_user.id == content.created_by || current_user.can?(:demote_primary_external_system, content)
            @errors.push({ message: "not allowed to demote content with id: #{content.id}" })
            @status = :forbidden
            return false
          end

          if external_system.id != content.external_source_id
            @errors.push({ message: 'cannot delete things from a different (external) system' })
            @status = :forbidden
            return false
          end
          true
        end
      end
    end
  end
end
