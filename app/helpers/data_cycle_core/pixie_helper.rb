# frozen_string_literal: true

module DataCycleCore
  # Decides where the pixies appear in the attribute editor and the content header, so the
  # partials ask one place instead of each feature's configuration.
  module PixieHelper
    # A text pixie's icon in the aiLector's dropdown. The wand stands for the dataPixies as a whole
    # (the dropdown's own button), so a pixie in its menu shows what it writes (#47876).
    TEXT_PIXIE_ICONS = {
      'description_pixie' => 'fa-file-text-o',
      'image_description_pixie' => 'fa-picture-o'
    }.freeze

    # The pixie feature, when it is allowed for this content -- memoized for the render.
    #
    # Feature::Base#configuration rebuilds its memoize key from content.schema and
    # content.collect_properties on every call, so one #allowed? walks and hashes the whole template
    # schema several times over: five for the annotationPixie, whose two backend dependencies are
    # each resolved twice. The helpers below ask it once per attribute of the form, and the answer
    # depends on nothing but the content -- a Bild with 17 editors paid about 120 of those walks per
    # render, and the upload mask pays the whole form once per uploaded file.
    #
    # A helper instance lives for exactly one render, so the memo needs no invalidation.
    #
    # @param name [String] the feature's class name, e.g. 'AnnotationPixie'
    # @param content [DataCycleCore::Thing, nil]
    # @return [Class, nil]
    def allowed_pixie(name, content)
      cache = (@allowed_pixie ||= {})
      cache_key = [name, content]
      return cache[cache_key] if cache.key?(cache_key)

      feature = DataCycleCore::Feature[name]
      cache[cache_key] = feature&.allowed?(content) ? feature : nil
    end

    # The eligible concept scheme when this classification attribute is the dedicated editor of one
    # the annotationPixie may suggest for, so the editor can render its generate button. nil
    # otherwise -- including for the shared universal_classifications, whose editors the pixie
    # renders (with their buttons) itself.
    #
    # @return [Hash, nil] { 'concept_scheme_id', 'concept_scheme_name', 'property_key' }
    def annotation_pixie_property(key:, definition:, options:, content:, **args)
      return unless definition&.dig('type') == 'classification'

      pixie = allowed_pixie('AnnotationPixie', contextual_content(key:, definition:, options:, content:, **args))
      return if pixie.nil?
      return unless attribute_editable?(key, definition, options, content)

      pixie.dedicated_property_for(content, key, current_user)
    end

    # Whether the annotationPixie renders its own classification editors into this attribute. A
    # concept scheme without an attribute of its own resolves to the shared universal_classifications
    # (see Feature::AnnotationPixie#undedicated_properties), which the classification editor renders
    # nothing for -- it carries no tree_label -- so the pixie's editors take its place and with it
    # its position in the form. A scheme that does have an attribute of its own is untouched: it
    # keeps that attribute's position and only gains the generate button (#annotation_pixie_property).
    #
    # @return [Boolean]
    def annotation_pixie_editors?(key:, definition:, options:, content:, **args)
      return false unless definition&.dig('type') == 'classification'
      # the pixie's editors are rendered from this very partial, with the shared attribute's
      # definition (tree_label merged in) -- without this they would each render the whole set again
      return false if options.is_a?(Hash) && options[:annotation_pixie_property].present?
      # the upload mask has its own place for the pixie: the first step of its dialog, next to the
      # attributes new_dialog.yml lists there
      return false if options.is_a?(Hash) && options[:edit_scope].to_s == 'new'

      pixie = allowed_pixie('AnnotationPixie', contextual_content(key:, definition:, options:, content:, **args))
      return false if pixie.nil?
      return false unless attribute_editable?(key, definition, options, content)

      pixie.undedicated_properties(content, current_user).any? { |property| property['property_key'] == key.to_s.attribute_name_from_key }
    end

    # Tooltip of a pixie's generate button. Several pixies can offer a button on one form -- the
    # annotationPixie's trees and focus point next to the imageDescriptionPixie's texts -- and none
    # of them owns the attribute it fills, so the button names the pixie that is about to write.
    #
    # @param feature [String] the feature's configuration key, e.g. 'annotation_pixie'
    # @param text [String] what this particular button does
    # @return [String] e.g. "annotationPixie: Vorschläge für Zielgruppen generieren"
    def pixie_button_tooltip(feature, text)
      "#{t("feature.#{feature}.title", locale: active_ui_locale)}: #{text}"
    end

    # @param pixie [String] e.g. 'description_pixie'
    # @return [String] its icon in the aiLector's dropdown (TEXT_PIXIE_ICONS), the wand for one
    #   without an icon of its own
    def text_pixie_icon(pixie)
      TEXT_PIXIE_ICONS.fetch(pixie.to_s, 'fa-magic')
    end

    # Whether this attribute may be filled from the image annotation, i.e. whether the
    # imageDescriptionPixie renders its generate button on the editor. The attribute opts in through
    # its own :features: block on the template (see Feature::ImageDescriptionPixie).
    #
    # @return [Boolean]
    def image_description_pixie_allowed?(key:, definition:, options:, content:, **args)
      contextual = contextual_content(key:, definition:, options:, content:, **args)
      pixie = allowed_pixie('ImageDescriptionPixie', contextual)
      return false if pixie.nil?
      return false if pixie.source_for(contextual, key.to_s.attribute_name_from_key).blank?

      attribute_editable?(key, definition, options, content)
    end

    # The compliancePixie checks the text wand offers for this attribute, keyed by check id; {}
    # where the attribute has none. Asked like AttributeEditorHelper#ai_lector_allowed?: the
    # opt-in on the owner of the attribute (an embedded block or the content), the ability on the
    # attribute as the form renders it. The check request is authorized again on its own.
    #
    # @return [Hash{String => Hash}]
    def compliance_pixie_checks(key:, definition:, options:, content:, scope: :update, **args)
      feature = DataCycleCore::Feature::CompliancePixie
      return {} unless feature.enabled?

      owner = compliance_owner(contextual_content(key:, definition:, options:, content:, **args))
      local_key = compliance_local_key(owner, key)
      return {} unless local_key && feature.allowed_attribute_key?(owner, local_key)
      return {} unless attribute_editable?(key, definition, options, content, scope) &&
                       can?(:compliance_pixie, DataCycleCore::DataAttribute.new(key, definition, options, content, scope))

      feature.offered_checks(owner, local_key, I18n.locale)
    end

    # The compliancePixie checks the content header offers: the configured checks of which at
    # least one discoverable field of this content, in the displayed locale, is offered. {} where
    # the feature is unavailable or the content has nothing to check.
    #
    # @param content [DataCycleCore::Thing]
    # @return [Hash{String => Hash}]
    def compliance_pixie_content_checks(content)
      feature = DataCycleCore::Feature::CompliancePixie
      return {} unless feature.discovery_allowed?(content) && content&.persisted? && !content.embedded? && can?(:show, content)

      fields = feature::FieldResolver.new(root: content, user: current_user, locale: I18n.locale, ui_locale: active_ui_locale).discover
      fields.each_with_object({}) do |field, checks|
        feature.offered_checks(field.owner, field.key, I18n.locale).each { |id, check| checks[id] ||= check }
      end
    end

    # The thing that owns an attribute for the compliancePixie. A text field of an object attribute
    # (thing[datahash][address][street]) renders with the object's OpenStructHash as parent, which
    # has no schema of its own: its thing is the owner, and "address[street]" its key there. A
    # nested object's OpenStructHash carries no parent, so it has no owner and no checks.
    #
    # @return [DataCycleCore::Thing, nil]
    def compliance_owner(owner)
      owner = owner.parent while owner.is_a?(DataCycleCore::OpenStructHash) && owner.parent
      owner if owner.respond_to?(:properties_for)
    end

    # The owner-local key of a form key: thing[datahash][additional_information][0][datahash][description]
    # on its block is "description", thing[datahash][address][description] on the content
    # "address[description]".
    #
    # @return [String, nil]
    def compliance_local_key(owner, key)
      path = key.to_s.attribute_path_from_key

      path.size.downto(1).each do |length|
        suffix = path.last(length)
        next unless owner&.properties_for(suffix)&.dig('type') == 'string'

        return suffix.attribute_key_from_path
      end

      nil
    end

    # Whether the descriptionPixie renders its generate button on this text attribute: on a content
    # that exists -- the text is written from the stored data, which the create dialog and the
    # upload mask do not have yet -- for a user its endpoint offers it to
    # (Feature::DescriptionPixie.offered?), so the button and the request it sends ask alike.
    #
    # @return [Boolean]
    def description_pixie_allowed?(key:, definition:, options:, content:, **args)
      contextual = contextual_content(key:, definition:, options:, content:, **args)
      return false unless contextual.try(:persisted?)

      DataCycleCore::Feature::DescriptionPixie.offered?(contextual, key.to_s.attribute_name_from_key, current_user)
    end

    # Whether the stockPixie renders its wand on this linked image attribute, asked like the
    # request it sends (Feature::StockPixie.offered?).
    #
    # @return [Boolean]
    def stock_pixie_allowed?(key:, definition:, options:, content:, **args)
      contextual = contextual_content(key:, definition:, options:, content:, **args)

      DataCycleCore::Feature::StockPixie.offered?(contextual, key.to_s.attribute_name_from_key, current_user)
    end
  end
end
