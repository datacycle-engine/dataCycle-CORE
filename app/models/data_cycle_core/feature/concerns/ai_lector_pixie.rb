# frozen_string_literal: true

module DataCycleCore
  module Feature
    module Concerns
      # Shared by the pixies that ask the model of the ai_lector backend feature (plugin gem
      # datacycle-feature-ai_lector) from a content's stored data (descriptionPixie, stockPixie): who
      # may have that model write an attribute, the backend each pixie asks through its own
      # :external_source:, and the content as the model reads it, configured per pixie with
      # :fields:, :include: and :classification_trees: in the v4 API's syntax.
      module AiLectorPixie
        # Some 7,500 tokens: a content that includes dozens of linked offers must not turn one click
        # into a request the model refuses for its length.
        MAX_SOURCE_LENGTH = 30_000
        # Stands for "no tree" in the renderer's classification_trees filter: a template whose named
        # trees do not exist -- an import creates them on its first run -- keeps no concept, where an
        # empty filter would keep every tree.
        NO_TREE = '00000000-0000-0000-0000-000000000000'
        # what a content is, on the document itself; below it the type of a concept or an address
        TYPE_KEY = '@type'
        # What describes the record rather than its subject, and reads alike for every content: the
        # head every rendered content carries (Extensions::MinimalThingV4) save its type -- the
        # record's timestamps, while an event's startDate is the subject's and stays --, the
        # document's context, the API's own links, the translations, a concept's scheme, the URL slug
        # and the content score.
        HOUSEKEEPING_KEYS = (
          DataCycleCore::ApiRenderer::Extensions::MinimalThingV4::MINIMAL_ATTRIBUTES.keys - [TYPE_KEY] +
          ['@context', 'dc:entityUrl', 'dc:multilingual', 'dc:translation', 'skos:inScheme', 'skos:topConceptOf', 'dc:slug', 'dc:contentScore']
        ).freeze
        # How to reach the subject rather than what it is, which the model has no use for: mail,
        # phone and fax wherever they are, and below the keys named in NESTED_CONTACT_KEYS the
        # contact person contact_info renders as the address's name (a POI's "Thomas Otti" was
        # written up as the restaurant's operator) and the coordinates beside a place's elevation.
        CONTACT_KEYS = ['email', 'telephone', 'faxNumber'].freeze
        NESTED_CONTACT_KEYS = { 'address' => ['name'], 'geo' => ['latitude', 'longitude'] }.freeze
        # a link or a licence, which says nothing about the subject
        URL_VALUE = %r{\Ahttps?://}
        # A schema.org term as a value -- a day of the week, PublicHolidays
        # (Schedule::DAY_OF_WEEK_MAPPING), an event's attendance mode, which datacycle-schema-tourism
        # names under pending.schema.org -- is the subject's and is read as its term.
        SCHEMA_ORG_TERM = %r{\Ahttps?://(?:pending\.)?schema\.org/(\w+)\z}

        # Whether the model may write this attribute for this user: the pixie is allowed for the
        # content, the user may write the attribute through its editor and have the model write it
        # (#model_allowed?). What a pixie asks beyond that is its own.
        #
        # @param content [DataCycleCore::Thing]
        # @param key [String] attribute key
        # @param user [DataCycleCore::User, nil]
        # @return [Boolean]
        def model_writable?(content, key, user)
          allowed?(content) && attribute_editable?(content, key, user) && model_allowed?(content, key, user)
        end

        # Whether the user may have the model write this attribute: the right the aiLector's own
        # dropdown asks for (AttributeEditorHelper#ai_lector_allowed?), which projects grant as
        # "data.pixies verwenden", so far to admins alone.
        #
        # @param content [DataCycleCore::Thing, nil]
        # @param key [String] attribute key
        # @param user [DataCycleCore::User, nil]
        # @return [Boolean]
        def model_allowed?(content, key, user)
          return false if content.blank? || user.blank?

          user.can?(:ai_lector, DataCycleCore::DataAttribute.new(key, content.properties_for(key), {}, content, :update))
        end

        # The backend asked for this attribute, through the pixie's :external_source: or, without
        # one, the ai_lector feature's own.
        #
        # @param content [DataCycleCore::Thing]
        # @param key [String] attribute key
        # @param user [DataCycleCore::User]
        # @param locale [String] the language the model works in
        # @return [Datacycle::Feature::AiLector::Base]
        def model(content, key, user, locale = I18n.locale)
          DataCycleCore::Feature['AiLector'].new(locale:, current_user: user, external_source: configuration(content, key)['external_source'])
        end

        # The content as the model reads it, for a description block its Thing#embedding_owner: the
        # v4 document narrowed to :fields:, widened by :include: and with dc:classification narrowed
        # to :classification_trees:, in the API's own syntax, then without what only describes the
        # record (#readable). Those are the attribute's, its template's or the feature-wide ones;
        # a block reads its content's under #embedding_key. Without :fields: it is the whole
        # document. A content often lacks the locale asked for -- an English text of German data --
        # and is then read in the one it has.
        #
        # @param content [DataCycleCore::Thing]
        # @param locale [String]
        # @param key [String, nil] the attribute the model writes
        # @return [String, nil] JSON, at most MAX_SOURCE_LENGTH long; nil for a document that says
        #   nothing but its type and name, which the model is then not asked about: from a POI named
        #   "TEST POI" the descriptionPixie's model made up "an attractive destination, easy to
        #   reach", and every call is billed.
        def source_data(content, locale, key: nil)
          source = content.embedding_owner
          return if source.nil?

          document = readable(rendered_document(source, locale, content.embedded? ? embedding_key(content) : key))
          return if document.except(TYPE_KEY, 'name').blank?

          json = document.to_json
          # cut as a string, so what lies beyond is lost unseen: the log names the content whose
          # :fields: or :include: to narrow
          Rails.logger.warn("[#{feature_key}] the data of #{source.id} cut from #{json.length} to #{MAX_SOURCE_LENGTH} characters") if json.length > MAX_SOURCE_LENGTH
          json.first(MAX_SOURCE_LENGTH)
        end

        private

        # The attribute of its Thing#embedding_owner that embeds a description block
        # (additional_information), under which that content's configuration is read for the block:
        # read without one, the :fields: or :include: of any other attribute would replace the
        # template's. Nil for a block nested in another one.
        def embedding_key(block)
          owner = block.embedding_owner
          block.content_content_b.where(content_a_id: owner.id).pick(:relation_a) if owner
        end

        # The language a content is read in: +locale+ where the content has it, else the first one
        # it has -- the renderer answers a missing translation with empty attributes, and the title
        # of a Place without it is 'NO_TRANSLATION'.
        #
        # @return [String, Symbol]
        def read_locale(content, locale)
          content.first_available_locale(locale) || locale
        end

        # The v4 document as a request with these parameters gets it, through the API's cache like
        # Mcp::ContentPayload, in #read_locale. A template's
        # :include: adds to the feature-wide one, which names what every content is read with
        # (an event's place on top of the concepts and blocks).
        #
        # @return [Hash] the content's node, empty when the renderer answers none
        def rendered_document(content, locale, key)
          config = configuration(content, key)
          json = DataCycleCore::ApiRenderer::ThingRendererV4.new(
            content:,
            language: [read_locale(content, locale).to_s],
            fields_parameters: Array.wrap(config['fields']),
            include_parameters: Array.wrap(configuration['include']) | Array.wrap(own_configuration(content, key)['include']),
            classification_trees_parameters: concept_scheme_ids(config['classification_trees'])
          ).render(:json)

          JSON.parse(json)['@graph']&.first || {}
        end

        # The document as far as it speaks about its subject: without HOUSEKEEPING_KEYS and the
        # (NESTED_)CONTACT_KEYS, without the TYPE_KEY of what it nests, without URLs (a schema.org
        # term becomes its name) and without long geometries (MasterData::DataConverter.long_geometry),
        # its markup turned into text (Utility::Sanitize::String.plain_text). A linked content that
        # was not included keeps nothing then and drops out, as does every value that empties.
        def readable(value, top: true)
          case value
          when ::Hash
            value.each_with_object({}) do |(key, item), document|
              next if HOUSEKEEPING_KEYS.include?(key) || CONTACT_KEYS.include?(key) || (key == TYPE_KEY && !top)

              item = item.except(*NESTED_CONTACT_KEYS[key]) if item.is_a?(::Hash) && NESTED_CONTACT_KEYS.key?(key)
              item = readable(item, top: false)
              document[key] = item unless empty_value?(item)
            end
          when ::Array then value.map { |item| readable(item, top: false) }.reject { |item| empty_value?(item) }
          when ::String then readable_text(value)
          else value
          end
        end

        def readable_text(value)
          return value[SCHEMA_ORG_TERM, 1] if value.match?(SCHEMA_ORG_TERM)
          return if value.match?(URL_VALUE) || DataCycleCore::MasterData::DataConverter.long_geometry(value)
          return value unless value.match?(/[<&]/)

          DataCycleCore::Utility::Sanitize::String.plain_text(value)
        end

        # false and 0 say something; nil, "" and what pruning emptied do not
        def empty_value?(value)
          value.nil? || ((value.is_a?(::Hash) || value.is_a?(::Array) || value.is_a?(::String)) && value.empty?)
        end

        # A name that does not exist is left out; one that is not visible in the API is filtered by
        # the renderer as in a request.
        #
        # @param names [Array<String>, nil] concept scheme names
        # @return [Array<String>] their ids, empty where no tree is named
        def concept_scheme_ids(names)
          names = Array.wrap(names).map(&:to_s).compact_blank
          return [] if names.blank?

          DataCycleCore::ConceptScheme.where(name: names).pluck(:id).presence || [NO_TREE]
        end
      end
    end
  end
end
