# frozen_string_literal: true

module DataCycleCore
  class EmbeddingSimilarity
    # Where the source vector of a similarity query comes from (#49844): another content's row, a
    # freetext term the space's model embeds, or a raw vector - and which vector space it is
    # compared in.
    #
    # Everything here reaches the database from request parameters, through the API contract or
    # unchecked through a stored filter parameter, so whatever cannot be used leaves the source
    # unresolvable rather than raising.
    module SourceResolution
      # The largest magnitude a pgvector element (float4) holds; beyond it, and for NaN or Infinity,
      # pgvector refuses the literal.
      FLOAT4_MAX = 3.4028234663852886e38
      # How long a term the provider could not embed is left alone, so the sort and the filter of one
      # request - and a burst of requests during an outage - wait for one failed call, not one each.
      QUERY_FAILURE_TTL = 1.minute
      # filter[similarTo][query] costs a provider request per distinct term. A term is cut to this
      # length, which bounds what one request costs, and its vector kept for QUERY_CACHE_TTL, which
      # makes a repeated term free; how many distinct terms a caller sends, neither bounds - core
      # throttles logins only (config/initializers/rack_attack.rb). The dashboard filter "Bilder zu"
      # costs the same: one request per term, which its count, its pages and its sort share.
      QUERY_MAX_LENGTH = 512
      QUERY_CACHE_TTL = 1.day

      private

      # Sets the space, the source content and the vector of +value+.
      #
      # A space the caller names but that resolves to nothing leaves the source unresolvable: the
      # caller asked for that space and no other, and falling back to the configured one would
      # answer from - and, for a term, pay for - a space nobody asked for.
      #
      # @param value [Hash] see EmbeddingSimilarity.build
      def resolve_source(value)
        if value['external_system'].present?
          @external_system = named_space(value['external_system'])
          return if @external_system.nil?
        end

        return resolve_thing_source(value['thing']) if value['thing'].present?

        @external_system ||= self.class.feature.try(:external_source)
        @vector = value['vector'].present? ? sanitized_vector(value['vector']) : vector_of_query(value['query'])
      end

      # @return [DataCycleCore::ExternalSystem, nil] nil for anything but the uuid, identifier or
      #   name of a system
      def named_space(value)
        return unless value.is_a?(::String)

        DataCycleCore::ExternalSystem.by_names_identifiers_or_ids(value).first
      end

      # The source content's own vector. Read straight from the table: no service is asked, so this
      # variant is free and cannot be used to drive up provider cost.
      #
      # Pins the external system when the caller named one; otherwise the space the embedding
      # feature configures for the content decides - the image space for an image, the text space
      # for anything else. Not the content's oldest row: after a provider switch that row lies in
      # the space being retired, and every query would stay there.
      def resolve_thing_source(thing_id)
        return unless thing_id.is_a?(::String) && thing_id.uuid?

        @source_thing_id = thing_id
        @external_system ||= configured_space_of(thing_id)
        return if external_system_id.blank?

        @vector = sanitized_vector(
          DataCycleCore::Embedding
            .where(thing_id:, external_system_id:)
            .where.not(embedding: nil)
            .pick(:embedding)
            &.to_a
        )
      end

      # @return [DataCycleCore::ExternalSystem, nil] nil for an unknown content, and for one the
      #   feature names no space for
      def configured_space_of(thing_id)
        content = DataCycleCore::Thing.find_by(id: thing_id)
        return if content.nil?

        self.class.feature.try(:external_source, content)
      end

      # A freetext term costs a request to the embedding provider, so its length is capped and its
      # answer cached under the space and the term; a disabled feature never gets here (see .build).
      #
      # A failure is kept for QUERY_FAILURE_TTL only, read before the call rather than through
      # #fetch: kept any longer, a term would stay unanswerable after the provider recovered.
      def vector_of_query(text)
        text = text.to_s.strip.first(QUERY_MAX_LENGTH)
        return if text.blank? || !self.class.feature.respond_to?(:embed_text)
        return if Rails.cache.read(query_cache_key(text, failed: true))

        cached = Rails.cache.read(query_cache_key(text))
        return cached if cached.present?

        vector = sanitized_vector(embedding_of(text))
        if vector.present?
          Rails.cache.write(query_cache_key(text), vector, expires_in: QUERY_CACHE_TTL)
        else
          Rails.cache.write(query_cache_key(text, failed: true), true, expires_in: QUERY_FAILURE_TTL)
        end

        vector
      end

      # Any failure answers nil and is logged - a provider outage, a misconfigured space, an answer
      # that is no vector. The answer is type checked before it is read, since
      # Feature::Embedding#embed_text answers a Struct carrying :error for a misconfigured provider,
      # and a Struct raises NameError on an unknown member.
      #
      # @return [Array, nil] the vector the provider answered with
      def embedding_of(text)
        result = self.class.feature.embed_text(text:, external_system:)
        return if result.nil? || result.respond_to?(:error) || !result.respond_to?(:[])

        result['embedding'] || result[:embedding]
      rescue StandardError => e
        Rails.logger.error("[similar_to] embedding the query term failed: #{e.class}: #{e.message}")
        nil
      end

      # SECURITY: the components end up inside a pgvector literal, and this is the injection
      # boundary - it answers nil unless every element is a finite Float within float4 range, so an
      # unresolvable source is refused before any SQL is built. Compare
      # Sortable::Proximity#order_params_for_geom, which coerces its coordinates the same way.
      #
      # @return [Array<Float>, nil] nil for anything that is not a usable vector
      def sanitized_vector(value)
        parsed = Array.wrap(value).map { |v| Float(v, exception: false) }
        return if parsed.empty? || parsed.size > MAX_DIMENSIONS
        return unless parsed.all? { |v| v&.finite? && v.abs <= FLOAT4_MAX }

        parsed
      end

      def query_cache_key(text, failed: false)
        "data_cycle_core:embedding_similarity:#{external_system_id}:#{Digest::SHA256.hexdigest(text)}#{':failed' if failed}"
      end
    end
  end
end
