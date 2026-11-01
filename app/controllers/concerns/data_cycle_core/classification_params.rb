# frozen_string_literal: true

module DataCycleCore
  # What ClassificationsController#create and #update take from the concept scheme and concept forms:
  # the permitted attributes, names and descriptions squished, minus those the current user may not set.
  module ClassificationParams
    extend ActiveSupport::Concern

    # #50677: params scope => attribute => the ability its form field is rendered under, enforced by
    # without_unpermitted_gated_attributes. Keep in sync with _concept_scheme_form and _concept_form.
    # ui_configs is dropped whole because :color is the only sub-key permitted and it is the gated one;
    # a second one would need this to map sub-keys instead.
    GATED_ATTRIBUTES = {
      concept_scheme: {
        name: :update,
        internal: :update_internal,
        mappable: :update_mappable,
        hidden_mappings: :update_hidden_mappings,
        change_behaviour: :update_change_behaviour
      },
      concept: {
        name: :update,
        uri: :update,
        assignable: :update,
        mapped_concept_ids: :map_classifications,
        internal: :update_internal,
        ui_configs: :set_color
      }
    }.freeze

    private

    # A new concept takes no mapped_concept_ids: the concept form offers mappings for a persisted concept
    # only, and only #update checks the tree's mappable flag before it queues them.
    def create_params
      return @create_params if defined? @create_params

      @create_params = begin
        params.dig(:concept_scheme, :visibility)&.delete_if(&:blank?)
        params.dig(:concept_scheme, :change_behaviour)&.delete_if(&:blank?)

        without_unpermitted_gated_attributes(
          normalize_names(params).permit(
            :concept_scheme_id,
            :parent_concept_id,
            concept_scheme: [:id, :name, :internal, :mappable, :hidden_mappings, { visibility: [], change_behaviour: [], translation: locale_params(:description) }],
            concept: [:id, :name, :internal, :uri, :assignable, :description, { translation: locale_params(:name, :description), ui_configs: [:color] }]
          )
        )
      end
    end

    def update_params
      return @update_params if defined? @update_params

      @update_params = begin
        params.dig(:concept_scheme, :visibility)&.delete_if(&:blank?)
        params.dig(:concept_scheme, :change_behaviour)&.delete_if(&:blank?)

        without_unpermitted_gated_attributes(
          normalize_names(params).permit(
            concept_scheme: [:id, :name, :internal, :mappable, :hidden_mappings, { visibility: [], change_behaviour: [], translation: locale_params(:description) }],
            concept: [:id, :name, :internal, :uri, :assignable, :description, { translation: locale_params(:name, :description), mapped_concept_ids: [], ui_configs: [:color] }]
          )
        )
      end
    end

    # #50677: attributes whose form field is gated on an ability beyond the one create/update authorize —
    # the forms disable or omit them for everyone else, so dropping the parameters here is what makes
    # those gates hold for a hand-crafted request too.
    def without_unpermitted_gated_attributes(permitted)
      GATED_ATTRIBUTES.each do |scope, gates|
        attributes = permitted[scope]
        next if attributes.blank?

        attributes = permitted[scope] = without_multiparameter_attributes(attributes)
        submitted = gates.slice(*submitted_attribute_names(attributes))
        next if submitted.blank?

        subject = gated_subject(scope, attributes[:id])
        denied = submitted.filter_map { |attribute, action| attribute if cannot?(action, subject) }

        permitted[scope] = without_attributes(attributes, denied) if denied.present?
      end

      permitted
    end

    # Rails permits a scalar's multiparameter form along with it (name(1), as date_select posts it), and
    # Active Record assigns a key with a parenthesis to the attribute named before it, so name(1) would
    # rename past the gate on name. No classification form sends one.
    def without_multiparameter_attributes(attributes)
      without_attributes(attributes, submitted_attribute_names(attributes).select { |name| name.to_s.include?('(') })
    end

    # translation carries a form's translated fields per locale ({ de: { name:, description: } }), so a
    # gate on name holds there as well
    def submitted_attribute_names(attributes)
      translated = attributes[:translation]&.values&.flat_map(&:keys)

      [*attributes.keys, *translated].map(&:to_sym)
    end

    def without_attributes(attributes, names)
      remaining = attributes.except(*names)
      remaining[:translation] = remaining[:translation].transform_values { |values| values.except(*names) } if remaining.key?(:translation)

      remaining
    end

    # the persisted record where there is one (the SubjectNotExternal-style segments of these abilities
    # only exclude external/internal subjects on an instance), the class on create
    def gated_subject(scope, id)
      model = case scope
              when :concept_scheme then DataCycleCore::ConceptScheme
              when :concept then DataCycleCore::Concept
              end

      model.find_by(id:) || model
    end

    def locale_params(*attributes)
      I18n.available_locales.map { |l| [{ l.to_sym => attributes }] }
    end

    def normalize_names(hash)
      hash.each do |k, v|
        if v.is_a?(Hash) || v.is_a?(ActionController::Parameters)
          normalize_names v
        elsif v.is_a?(Array)
          v.compact_blank!.flatten.each { |x| normalize_names(x) if x.is_a?(Hash) }
        elsif k.to_s.in?(['name', 'description']) && v.is_a?(String)
          hash[k] = v.squish.presence
        end
      end

      hash
    end
  end
end
