# frozen_string_literal: true

module DataCycleCore
  # The latest chats of a user in Open WebUI, which the AI cockpit's start page lists. dataCycle reads
  # them as the user, with a session of the user's own that Open WebUI exchanges for an access token
  # dataCycle issues to Open WebUI's OAuth client: no key of dataCycle's reaches anyone else's chats.
  #
  # Open WebUI limits the exchange per client IP, and every exchange comes from dataCycle's web
  # container, so the session is kept in the cache and reused until shortly before it expires.
  class OpenWebuiChats
    # how many chats the start page lists
    LIMIT = 5
    SNIPPET_LENGTH = 120
    # the token Open WebUI exchanges is revoked once the exchange is done, and lives no longer than
    # this should the revocation never come
    EXCHANGE_TOKEN_LIFETIME = 1.minute
    # Open WebUI issues a session for four weeks by default (JWT_EXPIRES_IN), which would leave a way
    # into the user's account in the cache that long.
    SESSION_CACHE_LIMIT = 1.day
    SESSION_EXPIRY_MARGIN = 5.minutes
    # what Open WebUI strips from an answer before it passes it on to a model: the collapsibles of
    # tool calls and reasoning, and images
    COLLAPSIBLES_AND_IMAGES = %r{<details\b[^<>]*>(?:(?!<details\b).)*?</details>|!\[[^\[\]]*\]\([^()]*\)}im
    MARKDOWN_LINE_START = /\A(?:[#>*+-]+|\d+[.)])\s+/
    MARKDOWN_EMPHASIS = /\*\*|__|`/

    # @!attribute snippet [String, nil] the start of the chat's latest answer, nil without one
    # @!attribute updated_at [ActiveSupport::TimeWithZone]
    Chat = Struct.new(:id, :title, :snippet, :updated_at, keyword_init: true)

    # @param user [DataCycleCore::User] who holds openwebui_chat
    # @return [Array<Chat>] the latest first, none for a user who never signed in to Open WebUI
    # @raise [DataCycleCore::OpenWebuiService::Error] while Open WebUI does not answer
    def self.recent(user, service: DataCycleCore::OpenWebuiService.new)
      new(user, service).recent
    end

    # @param user [DataCycleCore::User]
    # @param service [DataCycleCore::OpenWebuiService]
    def initialize(user, service)
      @user = user
      @service = service
    end

    # A stored session Open WebUI refuses makes way for a new one, once.
    #
    # @return [Array<Chat>]
    def recent
      chats_of(stored_session || new_session)
    rescue DataCycleCore::OpenWebuiService::SessionRefused
      Rails.cache.delete(cache_key)
      chats_of(new_session)
    end

    private

    def chats_of(session)
      return [] if session.nil?

      @service.chats(session).first(LIMIT).map do |chat|
        Chat.new(id: chat['id'], title: chat['title'], snippet: snippet(session, chat['id']), updated_at: Time.zone.at(chat['updated_at'].to_i))
      end
    end

    # The first line of the latest answer, as plain text as Markdown allows without parsing it. A chat
    # whose messages cannot be read loses its snippet, not its place in the list - and so do the
    # chats after it: an Open WebUI that timed out once would keep the request waiting for each.
    def snippet(session, id)
      return if @snippets_unavailable

      line = latest_answer(@service.chat(session, id).try(:dig, 'chat', 'history')).to_s
        .gsub(COLLAPSIBLES_AND_IMAGES, '')
        .lines
        .map(&:strip)
        .find(&:present?)
      return if line.nil?

      line.sub(MARKDOWN_LINE_START, '').gsub(MARKDOWN_EMPHASIS, '').slice(0, SNIPPET_LENGTH).presence
    rescue DataCycleCore::OpenWebuiService::Error
      @snippets_unavailable = true
      nil
    end

    # The answer of the branch Open WebUI shows: from history.currentId, the last message of that branch
    # rather than the one added last, back along parentId to the first message of the assistant.
    def latest_answer(history)
      messages = Hash(history.try(:[], 'messages'))
      id = history.try(:[], 'currentId')

      messages.size.times do
        message = messages[id]
        return if message.nil?
        return answer_text(message['content']) if message['role'] == 'assistant'

        id = message['parentId']
      end

      nil
    end

    # a message's content is a text, or a list of parts of which the text parts count
    def answer_text(content)
      return content unless content.is_a?(Array)

      content.filter_map { |part| part['text'] if part.is_a?(Hash) && part['type'] == 'text' }.join("\n")
    end

    def stored_session
      token = Rails.cache.read(cache_key)
      DataCycleCore::OpenWebuiService::Session.new(token) if token
    end

    # Issued to Open WebUI's client with the scopes of its sign in, but not `mcp`: Open WebUI reads
    # the user at /oauth/userinfo with it and maps their role from the `roles` claim, as at a sign in.
    def new_session
      application = DataCycleCore::OauthClient.named('Open WebUI').application
      raise DataCycleCore::OpenWebuiService::Error, "Open WebUI's OAuth client is not registered" if application.nil?

      access_token = Doorkeeper::AccessToken.create_for(application:, resource_owner: @user, scopes: DataCycleCore::OauthClient::IDENTITY_SCOPES, expires_in: EXCHANGE_TOKEN_LIFETIME.to_i)
      @service.exchange_token(access_token.plaintext_token)&.tap { |session| store(session) }
    ensure
      access_token&.revoke
    end

    def store(session)
      expires_in = SESSION_CACHE_LIMIT.to_i
      expires_in = [expires_in, session.expires_at.to_i - SESSION_EXPIRY_MARGIN.to_i - Time.current.to_i].min if session.expires_at
      Rails.cache.write(cache_key, session.token, expires_in:) if expires_in.positive?
    end

    def cache_key
      "data_cycle_core/open_webui_session/#{@user.id}"
    end
  end
end
