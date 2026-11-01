# frozen_string_literal: true

module DataCycleCore
  module Feature
    # descriptionPixie (#47878): suggests the description texts of a content -- the teaser and the
    # long text of a POI, an event, a tour -- written from the content's own data by the language
    # model of the ai_lector backend feature (plugin gem datacycle-feature-ai_lector), which it
    # composes through :dependencies: like every pixie.
    #
    # An attribute opts in with its own :features: block. What its text should be like is set there
    # or, for every attribute of the template, in the template's :features: block, which
    # Feature::Base#configuration merges underneath:
    #
    #   :features:
    #     :description_pixie:
    #       :tone: sachlich und einladend, ohne Superlative
    #       :fields: [name, address, dc:classification, openingHoursSpecification]
    #       :include: [dc:classification]
    #       :classification_trees: [POI - Kategorien]
    #   :properties:
    #     :description:
    #       :features:
    #         :description_pixie:
    #           :allowed: true
    #           :length: ein bis drei Sätze
    #
    # What a kind of text should be like can be set once under :types: (#instructions), and the
    # text of a description block, an embedded AdditionalInformation, is written from the content
    # it is part of (#offered?, #source_data).
    #
    # Like the other pixies it has no write path of its own: the suggestion is rendered into the
    # editor and persisted by the regular save.
    class DescriptionPixie < Base
      # The configuration keys handed to the backend besides the attribute's label, each optional.
      # The backend's prompt has a line per key (config/prompts/description.yml of
      # datacycle-feature-ai_lector), so a key added here needs its line there.
      INSTRUCTIONS = ['purpose', 'length', 'tone', 'requirements'].freeze
      # The classification a description block is typed by: Informationstypen in
      # datacycle-schema-base's AdditionalInformation and the legacy "Ergänzende Information", whose
      # internal names (description, text) are the flat attributes they replace.
      BLOCK_TYPE_KEY = 'type_of_information'

      class << self
        include DataCycleCore::Feature::Concerns::AiLectorPixie
        include DataCycleCore::Feature::Concerns::TextSuggestion

        # @return [Module] text suggestion action, mixed into the contents controller
        def controller_module
          DataCycleCore::Feature::ControllerFunctions::DescriptionPixie
        end

        # @return [Module] route for that action
        def routes_module
          DataCycleCore::Feature::Routes::DescriptionPixie
        end

        # Whether this user gets the wand of this attribute: opted in, one they may write, and one
        # they may have the language model write (#model_allowed?). A description block, any
        # embedded content, has it only as #block_offered? says. The cheap checks come first, since
        # every text editor of every form asks.
        #
        # @param content [DataCycleCore::Thing, nil]
        # @param key [String] attribute key
        # @param user [DataCycleCore::User, nil]
        # @return [Boolean]
        def offered?(content, key, user)
          return false unless enabled? && content.present? && includes_attribute_key(content, key)
          return false if content.embedded? && !block_offered?(content)

          model_writable?(content, key, user)
        end

        # The suggestion for one attribute, in the locale of the editor the wand sits in.
        #
        # @param content [DataCycleCore::Thing] a persisted content: the text is written from its
        #   stored data
        # @param key [String] attribute key
        # @param locale [String] the language to write in
        # @param user [DataCycleCore::User]
        # @raise [DataCycleCore::Generic::Common::Error::EndpointError, Faraday::Error] when the model
        #   cannot be reached or its answer did not finish
        # @return [String, nil] nil when the model answered nothing or was not asked (#source_data)
        def suggestion(content, key, locale, user)
          source = source_data(content, locale, key:)
          return if source.nil?

          text = model(content, key, user, locale).get_description(source:, **instructions(content, key))

          editor_text(text, content.properties_for(key))
        end

        # What the text is for: the attribute's label and its INSTRUCTIONS, each layer over the one
        # before: the feature-wide configuration, :types: for the kind of text, then the template
        # and the attribute (an event's description is its long text). The kind is a block's type,
        # else its name (most blocks carry none: Kurzbeschreibung, Parken), and for a flat attribute
        # its key (description, text: the types' internal names). A block's purpose defaults to its
        # type and name.
        #
        # Label, type and name are read in the system's first UI language, which templates and
        # :types: are written in: in English a POI's teaser is just "Text". The label goes without
        # the "(de)" a form puts behind a translated attribute.
        #
        # @param content [DataCycleCore::Thing]
        # @param key [String] attribute key
        # @return [Hash{Symbol => String}] attribute plus the INSTRUCTIONS that are configured
        def instructions(content, key)
          locale = DataCycleCore.ui_locales.first
          block = content.embedded?
          block_type = content.public_send(BLOCK_TYPE_KEY).first if block && content.property_names.include?(BLOCK_TYPE_KEY)
          block_name, purpose = I18n.with_locale(content.first_available_locale(locale)) do
            name = content.name.presence if block && content.property_names.include?('name')
            [name, block_purpose(block_type, name)]
          end
          kind = configuration(content, key).dig('types', block ? block_type&.internal_name || block_name : key).to_h
          values = configuration.slice(*INSTRUCTIONS).merge(kind).merge(own_configuration(content, key).slice(*INSTRUCTIONS))
          values['purpose'] ||= purpose
          label = DataCycleCore::Thing.human_attribute_name(key, { base: content, definition: content.properties_for(key), locale:, locale_string: false })

          INSTRUCTIONS.to_h { |name| [name.to_sym, values[name].presence] }.compact.merge(attribute: label)
        end

        private

        # Where the one content a description block is part of (Thing#embedding_owner) opts blocks
        # in with :blocks: true: that content's configuration names the data the block is written
        # from, and most templates embedding the block configure none. A block several contents
        # share (ReusableEmbedded) has no wand, as the request does not say which of them it is
        # written from and authorized through, and neither has a block nested in another one.
        def block_offered?(block)
          key = embedding_key(block)

          key.present? && configuration(block.embedding_owner, key)['blocks'] && block.related_contents.one?
        end

        # A description block's type as the schema names and describes it, and the block's own
        # name: "description, Kurzbeschreibung: Anreise mit dem Rad", or "Parken" for a block that
        # carries no type.
        def block_purpose(type, name)
          described = [type.internal_name, DataCycleCore::Utility::Sanitize::String.plain_text(type.description), type.uri].compact_blank.uniq.join(', ') if type

          [described, name].compact_blank.join(': ').presence
        end
      end
    end
  end
end
