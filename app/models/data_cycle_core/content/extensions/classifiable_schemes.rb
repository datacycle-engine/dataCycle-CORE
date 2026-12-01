# frozen_string_literal: true

module DataCycleCore
  module Content
    module Extensions
      # Which concept schemes a user may classify this content on, and through which attribute.
      #
      # In core rather than in the content_classifier gem that first needed it, because nothing in
      # the resolution is gem specific: ConceptScheme.visible, #classification_properties,
      # #overlay_property_names_for and the universal_classifications convention are all core's, and
      # the only tie to the gem is the visibility context a project marks its schemes with -- data,
      # like the 'api' and 'tree_view' contexts core already reads. Feature::AnnotationPixie and the
      # gem's endpoints answer from this one implementation, so core's test suite pins the behaviour
      # the gem ships rather than a stand-in's approximation of it.
      module ClassifiableSchemes
        extend ActiveSupport::Concern

        # The visibility context each pixie reads, i.e. the checkbox a project ticks on a concept
        # scheme to offer it there (#47879). ConceptScheme owns the vocabulary: these are the members
        # of its :content_tools group. The classificationPixie keeps the context it had before the
        # annotationPixie got its own, because the backend feature it belongs to is named after it.
        PIXIE_VISIBILITIES = {
          'classification_pixie' => 'content_classifier',
          'annotation_pixie' => 'annotation_pixie'
        }.freeze
        # the pixie a caller that names none answers for -- the content_classifier gem's endpoints
        # served the classificationPixie alone before the annotationPixie existed
        DEFAULT_PIXIE = 'classification_pixie'
        # the shared attribute a scheme without a dedicated one is classified through
        UNIVERSAL_PROPERTY_NAME = 'universal_classifications'

        # Memoized per user and pixie for the life of this instance: one request asks it once per
        # pixie button and once more for the block that renders them, and the answer depends on
        # nothing else.
        #
        # The pixie's own feature has to be allowed on this content as well, e.g. the annotationPixie
        # only on images: the name can arrive as a request parameter of the classifier's shared
        # /things/:id/classify, and naming the annotationPixie on an Artikel must not unlock the
        # schemes ticked for it there.
        #
        # @param user [DataCycleCore::User, nil]
        # @param pixie [String, nil] a key of PIXIE_VISIBILITIES, nil for DEFAULT_PIXIE; any other
        #   name is offered nothing
        # @return [Array<Hash>] { 'concept_scheme_name', 'property_key', 'concept_scheme_id' } for
        #   each scheme the user may classify this content on, in scheme name order
        def allowed_properties_for_user(user, pixie: nil)
          pixie = (pixie || DEFAULT_PIXIE).to_s
          visibility = PIXIE_VISIBILITIES[pixie]
          return [] if user.blank? || visibility.nil?

          @allowed_properties_for_user ||= {}
          @allowed_properties_for_user[[pixie, user.id]] ||=
            DataCycleCore::Feature[pixie]&.allowed?(self) ? resolve_allowed_properties_for_user(user, visibility) : []
        end

        # The attribute one scheme is classified through: the scheme's own, an overlay of it the user
        # may write where the original is read only, or the shared universal_classifications.
        #
        # A scheme whose own attribute follows the template, Inhaltstypen through data_type, is classified
        # through none of the three: universal_classifications would give the content a second
        # Inhaltstyp, which a filter on it matches (#53645).
        #
        # Public because it is also the write path's re-verification: an apply request names the
        # property key the form was rendered with, and the content_classifier gem's
        # Base#resolve_property_name_for_apply resolves it again through here so a tampered request
        # cannot write an attribute the user may not edit.
        #
        # @param scheme_properties [Hash] the classification properties that name one scheme
        # @param user [DataCycleCore::User, nil]
        # @return [String, nil] nil when the user may write none of the three, or the scheme follows the
        #   template through its own attribute
        def classifiable_property_name(scheme_properties, user)
          return if user.blank?
          return if scheme_properties.keys.intersect?(DefaultValue::CONTENT_TYPE_CLASSIFICATION_KEYS)

          property_name = scheme_properties.keys.first

          if property_name.present?
            return property_name if classifiable_attribute?(property_name, user)

            overlay_name = overlay_property_names_for(property_name, exclude_types: 'overlay')
              .find { |name| classifiable_attribute?(name, user) }
            return overlay_name if overlay_name.present?
          end

          UNIVERSAL_PROPERTY_NAME if classifiable_attribute?(UNIVERSAL_PROPERTY_NAME, user)
        end

        # @return [Boolean] whether this attribute has an editor the user may write, which is what
        #   makes it usable for classifying -- both the pixie's suggestions and the classifier's
        #   apply go through the ordinary form
        def classifiable_attribute?(property_name, user)
          DataCycleCore::Feature::Base.attribute_editable?(self, property_name, user)
        end

        private

        def resolve_allowed_properties_for_user(user, visibility)
          # hoisted: #classification_properties is #property_selector, which rebuilds a filtered copy
          # of every property definition on each call and does not depend on the scheme
          properties = classification_properties

          DataCycleCore::ConceptScheme.visible(visibility).order(:name).filter_map do |scheme|
            scheme_properties = properties.select do |_key, definition|
              definition.is_a?(::Hash) && (definition['tree_label'].to_s == scheme.name || definition['universal'])
            end

            property_key = classifiable_property_name(scheme_properties, user)
            next if property_key.blank?

            { 'concept_scheme_name' => scheme.name, 'property_key' => property_key, 'concept_scheme_id' => scheme.id }
          end
        end
      end
    end
  end
end
