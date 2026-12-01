# frozen_string_literal: true

module DataCycleCore
  module Feature
    module ControllerFunctions
      # Check and listing actions of the compliancePixie (DataCycleCore::Feature::CompliancePixie),
      # mixed into the contents controller while that feature is enabled.
      #
      # Every guard runs before a field value is read, the result cache is asked or the model is
      # called: feature and backend, request shape, the root (show, or create for a new one), then
      # FieldResolver's per-field opt-in, visibility and :compliance_pixie ability. A cached result
      # therefore never reaches a user who could not have triggered the check.
      module CompliancePixie
        extend ActiveSupport::Concern

        included do
          rescue_from DataCycleCore::Feature::CompliancePixie::RequestError, with: :render_compliance_error
        end

        # POST one field's check. The text is the editor's current value when +text+ is sent (also
        # an explicit ""), otherwise the stored value of the persisted field.
        def compliance_check
          compliance_feature_available!
          locale = compliance_locale
          check_id = compliance_check_id
          text = compliance_text
          create_scope = compliance_create_scope
          root = compliance_check_root(text_sent: !text.nil?, create_scope:)
          field = compliance_resolver(root, locale, create_scope:).resolve(params[:field], explicit_text: !text.nil?)
          check = DataCycleCore::Feature::CompliancePixie.offered_check(field.owner, field.key, check_id, locale)
          raise compliance_error('invalid_check') if check.nil?

          render json: DataCycleCore::Feature::CompliancePixie::CheckService.new(field:, check_id:, check:, text:, user: current_user, ui_locale: helpers.active_ui_locale).call
        end

        # GET the Turbo frame listing every nonempty field of a content one check applies to.
        # Listing reads stored values only; each entry carries the descriptor its check posts back.
        def compliance_pixie
          compliance_feature_available!
          @compliance_locale = compliance_locale
          @compliance_check_id = compliance_check_id
          @content = compliance_existing_root(params[:id], nil)
          @compliance_fields = compliance_resolver(@content, @compliance_locale).discover.select do |field|
            DataCycleCore::Feature::CompliancePixie.offered_check(field.owner, field.key, @compliance_check_id, @compliance_locale)
          end
          raise compliance_error('invalid_check') if @compliance_fields.empty? && !compliance_known_check?

          render 'data_cycle_core/contents/compliance_pixie', layout: false
        end

        # PATCH the final texts a reviewer accepted for one content, as one normal save. Refused as a
        # whole without update rights, while another user holds the content lock, or for any
        # malformed, foreign or duplicate field; single fields are skipped when stale, read-only,
        # no longer eligible or unchanged.
        def compliance_apply
          compliance_feature_available!
          locale = compliance_locale
          check_id = compliance_check_id
          root = compliance_existing_root(params[:id], nil)
          raise compliance_error('forbidden') if current_user.cannot?(:update, root)

          render json: DataCycleCore::Feature::CompliancePixie::ApplyService.new(root:, user: current_user, locale:, check_id:, fields: params[:fields], ui_locale: helpers.active_ui_locale).call
        end

        private

        # A feature drawn at boot whose backend has since been disabled answers 403, not 404: the
        # route exists and the refusal is about availability, which the client shows as such.
        def compliance_feature_available!
          raise compliance_error('feature_unavailable') unless DataCycleCore::Feature::CompliancePixie.discovery_allowed?
        end

        def compliance_locale
          locale = params[:locale]
          raise compliance_error('invalid_request') unless locale.is_a?(::String) && I18n.available_locales.include?(locale.to_sym)

          locale
        end

        def compliance_check_id
          check_id = params[:check]
          raise compliance_error('invalid_request') unless check_id.is_a?(::String) && check_id.present?

          check_id
        end

        # nil when no text was sent; "" when an empty editor was. null, arrays and objects are no
        # text at all and are refused rather than read as either.
        def compliance_text
          return unless params.key?(:text)
          raise compliance_error('invalid_request') unless params[:text].is_a?(::String)

          params[:text]
        end

        # The creatable scope of the new form a check comes from (its hidden "scope", e.g. backend),
        # asked with :create the way ContentsController#create asks it; nil from an edit form.
        def compliance_create_scope
          scope = params[:scope]
          raise compliance_error('invalid_request') unless scope.nil? || scope.is_a?(::String)

          scope.presence
        end

        # A template_name may stand in for a content not saved yet, never for an existing one: sent
        # alongside a thing_id it has to name that content's own template.
        def compliance_check_root(text_sent:, create_scope: nil)
          thing_id = params[:thing_id]
          template_name = params[:template_name]
          raise compliance_error('invalid_request') unless [thing_id, template_name].all? { |value| value.nil? || value.is_a?(::String) }
          return compliance_existing_root(thing_id, template_name) if thing_id.present?
          raise compliance_error('invalid_request') if template_name.blank? || !text_sent

          root = DataCycleCore::Thing.new(template_name:)
          raise compliance_error('invalid_request') if root.template_missing? || root.embedded?
          raise compliance_error('forbidden') if current_user.cannot?(:create, root, create_scope)

          root
        rescue ActiveModel::MissingAttributeError # unknown template name
          raise compliance_error('invalid_request')
        end

        # An embedded block is no root: its detail page redirects to its parent, and checking it
        # directly would skip the visibility of the relation it sits in. The template comparison
        # waits for the show check, so a 400 cannot reveal the template of a hidden content.
        def compliance_existing_root(thing_id, template_name)
          root = DataCycleCore::Thing.find_by(id: thing_id)
          raise compliance_error('not_found') if root.nil?
          raise compliance_error('forbidden') if current_user.cannot?(:show, root)
          raise compliance_error('invalid_request') if root.embedded?
          raise compliance_error('invalid_request') if template_name.present? && template_name != root.template_name

          root
        end

        # A check id no field of the content offers is still a valid one if the feature itself
        # configures it. An empty listing then means "nothing to check", not a wrong check.
        def compliance_known_check?
          DataCycleCore::Feature::CompliancePixie.known_check?(@content, nil, @compliance_check_id, @compliance_locale)
        end

        def compliance_resolver(root, locale, create_scope: nil)
          DataCycleCore::Feature::CompliancePixie::FieldResolver.new(root:, user: current_user, locale:, ui_locale: helpers.active_ui_locale, create_scope:)
        end

        def compliance_error(code)
          DataCycleCore::Feature::CompliancePixie::RequestError.new(code)
        end

        def render_compliance_error(error)
          body = error.response_body(locale: helpers.active_ui_locale)
          return render json: body, status: error.status unless action_name == 'compliance_pixie'

          @compliance_error = body[:error]
          render 'data_cycle_core/contents/compliance_pixie', layout: false, status: error.status
        end
      end
    end
  end
end
