# frozen_string_literal: true

module DataCycleCore
  module Feature
    # stockPixie (#47882): draws a stock image for a content from its own stored data, through the
    # image model of the ai_lector backend feature (plugin gem datacycle-feature-ai_lector), which it
    # composes through :dependencies: like every pixie. A linked image attribute opts in with its own
    # :features: block; style, motif and aspect ratio are set feature-wide or per template, which
    # Feature::Base#configuration merges underneath:
    #
    #   :features:
    #     :stock_pixie:
    #       :motif: die Landschaft der Region, zur Jahreszeit der Veranstaltung
    #   :properties:
    #     :image:
    #       :features:
    #         :stock_pixie:
    #           :allowed: true
    #
    # A drawn image is only shown (#preview) until the editor accepts it (#accept), which makes it a
    # content of the attribute's image template, linked by the regular save like an upload. Until
    # then it is kept by the editor's browser, not by the server, so an image that is not accepted
    # leaves neither a content nor a file behind -- Rails.cache would not do: development runs on
    # :null_store unless caching is switched on.
    class StockPixie < Base
      # The configuration keys handed to the backend, each optional; its prompt has a line per key
      # (config/prompts/stock_image.yml of datacycle-feature-ai_lector).
      INSTRUCTIONS = ['style', 'motif'].freeze
      # what the editor may ask for in one image, long enough for a few wishes
      MAX_NOTE_LENGTH = 500
      # How long a drawn image may be accepted. Every new version is billed, so the editor is told
      # to ask for another one rather than the server drawing it again on its own.
      PREVIEW_TTL = 30.minutes
      # what the signature of a preview is for, so no other signed message passes for one
      PREVIEW_PURPOSE = :stock_pixie
      # the images an <img> shows from a data URL, each with the extension its file gets
      MEDIA_TYPES = { 'image/png' => 'png', 'image/jpeg' => 'jpg', 'image/webp' => 'webp' }.freeze
      # The external system every accepted image is a duplicate of, created on first use: the
      # dashboard's filter "Externes System" (type Duplikat) finds the images by it.
      EXTERNAL_SYSTEM_NAME = 'dataPixies'
      EXTERNAL_SYSTEM_IDENTIFIER = 'data-pixies'
      # The contributor every accepted image carries (docs/ai_agent.md): the image itself is
      # generated, unlike a generated ALT text, which is only AIInvolved.
      AI_AGENT = DataCycleCore::Generic::Common::DataReferenceTransformations::AiAgentReference.new('odta:AIGenerated', 'stockPixie').freeze
      # the right to create the image template where the attribute's object browser asks for it
      CREATE_SCOPE = 'object_browser'
      # the :aspect_ratio: an image model takes, e.g. "16:9"
      ASPECT_RATIO = /\A\d+:\d+\z/

      class << self
        include DataCycleCore::Feature::Concerns::AiLectorPixie

        # @return [Module] preview and accept actions, mixed into the contents controller
        def controller_module
          DataCycleCore::Feature::ControllerFunctions::StockPixie
        end

        # @return [Module] routes for those actions
        def routes_module
          DataCycleCore::Feature::Routes::StockPixie
        end

        # Whether this user gets the wand of this attribute: an attribute that opted in on a stored
        # content of its own -- the image is drawn from the stored data, which an embedded content
        # reads from its owner --, links an image template, and one the model may write for the user
        # (#model_writable?), who may create an image too. Without an :external_source: the
        # backend would ask the ai_lector feature's own system, a language model, so there is no
        # wand. The cheap checks come first, since every linked editor of every form asks.
        #
        # @param content [DataCycleCore::Thing, nil]
        # @param key [String] attribute key
        # @param user [DataCycleCore::User, nil]
        # @return [Boolean]
        def offered?(content, key, user)
          return false unless enabled? && content.try(:persisted?) && !content.embedded? && includes_attribute_key(content, key)
          return false if configuration(content, key)['external_source'].blank?

          template = image_template(content, key)
          return false if template.nil? || user.nil?

          model_writable?(content, key, user) && user.can?(:create, template, CREATE_SCOPE)
        end

        # The image template the attribute links, as the template thing an accepted image is
        # created from; nil for an attribute that links anything else.
        #
        # @param content [DataCycleCore::Thing]
        # @param key [String] attribute key
        # @return [DataCycleCore::Thing, nil]
        def image_template(content, key)
          template_name = content.properties_for(key)&.dig('template_name')
          return unless template_name.is_a?(::String)

          template = DataCycleCore::ThingTemplate.cached_by_template_name(template_name)&.template_thing
          template if DataCycleCore::Feature::Concerns::ImageContent.image_content?(template)
        end

        # A new image for the attribute, kept for the editor to accept.
        #
        # @param content [DataCycleCore::Thing] a persisted content
        # @param key [String] attribute key
        # @param user [DataCycleCore::User]
        # @param locale [String] the language the content is read in
        # @param note [String, nil] what the editor asks for, ahead of the configured style and motif
        # @raise [DataCycleCore::Generic::Common::Error::EndpointError, Faraday::Error] when the model
        #   cannot be reached or drew no image of MEDIA_TYPES (status :no_image), which is a failure
        #   of the model and not too little data
        # @return [Hash, nil] { image: <data URL>, signature: }, the signature #accept requires;
        #   nil when the content says too little to draw from (#source_data)
        def preview(content, key, user, locale:, note: nil)
          source = source_data(content, locale, key:)
          return if source.nil?

          drawn = model(content, key, user, locale).get_stock_image(
            source:,
            aspect_ratio: aspect_ratio(content, key),
            note: note.to_s.squish.first(MAX_NOTE_LENGTH).presence,
            **instructions(content, key)
          )
          raise DataCycleCore::Generic::Common::Error::EndpointError.new("no image to show: #{drawn&.dig(:media_type).inspect}", nil, :no_image) unless MEDIA_TYPES.key?(drawn&.dig(:media_type))

          image = "data:#{drawn[:media_type]};base64,#{drawn[:data]}"
          signature = preview_verifier.generate(preview_claim(content, key, user, image), expires_in: PREVIEW_TTL, purpose: PREVIEW_PURPOSE)

          { image:, signature: }
        end

        # The accepted preview as a content of the attribute's image template: its file, the
        # content's name, the configured :defaults: (rights and author) and the AI_AGENT, filed
        # under the EXTERNAL_SYSTEM_NAME. Only an image #preview drew for this user, content and
        # attribute is accepted, so none passes for a generated one that was not. The asset is
        # stored first, so its file is removed again when the content is not created.
        #
        # The image is created in the language the content is read in (#read_locale), so it is named
        # like the content whose data it was drawn from.
        #
        # @param image [String] the data URL #preview answered
        # @param signature [String] its signature
        # @raise [ActiveRecord::RecordInvalid] when the image content is not valid
        # @return [DataCycleCore::Thing, nil] nil for a preview that expired or was not drawn so
        def accept(content, key, user, image:, signature:, locale:)
          return unless preview_verifier.verified(signature.to_s, purpose: PREVIEW_PURPOSE) == preview_claim(content, key, user, image)

          I18n.with_locale(read_locale(content, locale)) do
            template = image_template(content, key)
            asset = template.asset_class.create!(name: file_name(content, image), base64_file_blob: image, creator_id: user.id)

            begin
              create_image(template, image_data(content, key, template, asset), user)
            rescue StandardError
              asset.destroy
              raise
            end
          end
        end

        private

        # What a preview's signature vouches for: this image, drawn for this user, content and
        # attribute. The digest stands for the image, which is some megabytes of base64.
        def preview_claim(content, key, user, image)
          [user.id, content.id, key.to_s.attribute_name_from_key, Digest::SHA256.hexdigest(image.to_s)].join(':')
        end

        def preview_verifier
          Rails.application.message_verifier(PREVIEW_PURPOSE)
        end

        # The image content and its sync to the external system in one transaction, so no image is
        # left without the mark that tells it from a photograph.
        def create_image(template, data, user)
          DataCycleCore::Thing.transaction do
            thing = DataCycleCore::DataHashService.create_internal_object(template.template_name, { datahash: data }, user)
            raise ActiveRecord::RecordInvalid, thing unless thing.persisted?

            thing.add_external_system_data(external_system, nil, nil, DataCycleCore::ExternalSystemSync::SYNC_TYPES[:duplicate], thing.id)
            thing
          end
        end

        # @return [Hash{Symbol => String}] the INSTRUCTIONS that are configured
        def instructions(content, key)
          configuration(content, key).slice(*INSTRUCTIONS).compact_blank.symbolize_keys
        end

        # The configured :aspect_ratio: where it is one (ASPECT_RATIO), else nil, which leaves the
        # ratio to the model. YAML reads an unquoted 16:9 as the base-60 integer 58140, which would
        # fail every image, so anything else is logged and left out.
        #
        # @return [String, nil]
        def aspect_ratio(content, key)
          ratio = configuration(content, key)['aspect_ratio']
          return if ratio.blank?
          return ratio if ratio.is_a?(::String) && ratio.match?(ASPECT_RATIO)

          Rails.logger.warn("[#{feature_key}] :aspect_ratio: #{ratio.inspect} of #{content.template_name} is not a ratio like \"16:9\" (quoted in YAML), the model's own is used")
          nil
        end

        # the content's title with the extension of the data URL's media type, which #preview chose
        # from MEDIA_TYPES
        def file_name(content, image)
          "#{content.title.to_s.parameterize.presence || feature_key}.#{MEDIA_TYPES.fetch(image[%r{\Adata:([\w/+.-]+);}, 1])}"
        end

        # What the image content is created with; a default for an attribute the template lacks is
        # left out rather than failing the image. The AI_AGENT is the mark the EU AI Act asks for,
        # so an image template without contributors (no ai_involvement mixin) or an agent that cannot
        # be resolved (its template or the degree's concept missing) is logged rather than passed
        # over in silence.
        def image_data(content, key, template, asset)
          defaults = configuration(content, key)['defaults'].to_h.slice(*template.property_names)
          data = defaults.merge(template.asset_property_names.first => asset.id, 'name' => content.title)
          contributor_key = DataCycleCore::MasterData::Templates::Extensions::Generated::CONTRIBUTOR_PROPERTY_KEY
          unless template.property_names.include?(contributor_key)
            Rails.logger.warn("[#{feature_key}] #{template.template_name} has no #{contributor_key}: the image of #{content.id} is not linked to an AI agent")
            return data
          end

          agent = DataCycleCore::AiAgentService.find_or_create(AI_AGENT)
          return data.merge(contributor_key => Array.wrap(data[contributor_key]) | [agent.id]) if agent

          Rails.logger.warn("[#{feature_key}] no AI agent #{AI_AGENT.to_h} for the image of #{content.id}")
          data
        end

        # The external system is shared reference data without credentials, so it is created on
        # first use; the lock keeps two editors accepting at once from creating it twice, as the
        # identifier has no unique index.
        def external_system
          DataCycleCore::ExternalSystem.transaction(requires_new: true) do
            DataCycleCore::ExternalSystem.connection.execute(
              DataCycleCore::ExternalSystem.sanitize_sql_array(['SELECT pg_advisory_xact_lock(hashtext(?))', EXTERNAL_SYSTEM_IDENTIFIER])
            )

            DataCycleCore::ExternalSystem.find_by(identifier: EXTERNAL_SYSTEM_IDENTIFIER) ||
              DataCycleCore::ExternalSystem.create!(name: EXTERNAL_SYSTEM_NAME, identifier: EXTERNAL_SYSTEM_IDENTIFIER)
          end
        end
      end
    end
  end
end
