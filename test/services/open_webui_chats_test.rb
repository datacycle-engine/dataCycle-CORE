# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class OpenWebuiChatsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    Session = DataCycleCore::OpenWebuiService::Session

    # Open WebUI as OpenWebuiService answers for it, keeping the access tokens it was handed to
    # exchange and whether each of them was still valid then.
    class FakeOpenWebui
      attr_reader :exchanged, :valid_while_exchanged, :details_asked
      attr_accessor :sessions, :refused

      def initialize(chats: [], details: {})
        @chats = chats
        @details = details
        @sessions = [Session.new('jwt-1', nil), Session.new('jwt-2', nil)]
        @refused = []
        @exchanged = []
        @valid_while_exchanged = []
        @details_asked = []
      end

      def exchange_token(token)
        @exchanged.push(Doorkeeper::AccessToken.by_token(token))
        @valid_while_exchanged.push(@exchanged.last.accessible?)
        @sessions.shift
      end

      def chats(session)
        raise DataCycleCore::OpenWebuiService::SessionRefused, 'refused' if @refused.include?(session.token)

        @chats
      end

      def chat(_session, id)
        @details_asked.push(id)
        detail = @details[id]
        raise detail if detail.is_a?(Exception)

        { 'id' => id, 'chat' => { 'history' => detail } }
      end
    end

    setup do
      @user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      @previous_client_id = ENV.fetch('OPENWEBUI_OAUTH_CLIENT_ID', nil)
      @application = Doorkeeper::Application.create!(name: 'Open WebUI', redirect_uri: 'https://ai.example.com/oauth/oidc/callback', scopes: 'openid profile email roles mcp')
      ENV['OPENWEBUI_OAUTH_CLIENT_ID'] = @application.uid
      Rails.cache.clear
    end

    teardown do
      ENV['OPENWEBUI_OAUTH_CLIENT_ID'] = @previous_client_id
      @application.destroy
    end

    def recent(open_webui)
      DataCycleCore::OpenWebuiChats.recent(@user, service: open_webui)
    end

    def chat(id, updated_at = 1_761_600_000)
      { 'id' => id, 'title' => "Chat #{id}", 'updated_at' => updated_at, 'created_at' => 1_761_500_000 }
    end

    # history.currentId and the messages by id, each pointing to the one it answers or follows
    def history(current_id, **messages)
      { 'currentId' => current_id.to_s, 'messages' => messages.to_h { |id, (role, content, parent_id)| [id.to_s, { 'id' => id.to_s, 'role' => role, 'content' => content, 'parentId' => parent_id&.to_s }] } }
    end

    test "the chats are read with a session Open WebUI exchanges for a short token of its own client's" do
      open_webui = FakeOpenWebui.new(chats: [chat('c1')])

      chats = recent(open_webui)

      assert_equal([['c1', 'Chat c1', Time.zone.at(1_761_600_000)]], chats.map { |item| [item.id, item.title, item.updated_at] })

      access_token = open_webui.exchanged.sole

      assert_equal [@application.id, @user.id, 60], [access_token.application_id, access_token.resource_owner_id, access_token.expires_in]
      # the sign in's scopes, which reach /oauth/userinfo and the roles claim, but not the MCP mounts
      assert_equal DataCycleCore::OauthClient::IDENTITY_SCOPES.split, access_token.scopes.to_a
      assert_equal [true], open_webui.valid_while_exchanged
      assert_predicate access_token.reload, :revoked?
    end

    test 'the session is reused until five minutes before it expires, for a day at most' do
      open_webui = FakeOpenWebui.new(chats: [chat('c1')])
      open_webui.sessions = [Session.new('jwt-1', 10.minutes.from_now.to_i), Session.new('jwt-2', nil), Session.new('jwt-3', nil)]

      recent(open_webui)
      travel(4.minutes) { recent(open_webui) }

      assert_equal 1, open_webui.exchanged.size

      travel(6.minutes) { recent(open_webui) }

      assert_equal 2, open_webui.exchanged.size

      travel(6.minutes + 1.day - 1.minute) { recent(open_webui) }

      assert_equal 2, open_webui.exchanged.size

      travel(6.minutes + 1.day + 1.minute) { recent(open_webui) }

      assert_equal 3, open_webui.exchanged.size
    end

    test 'a stored session Open WebUI refuses gives way to a new one' do
      open_webui = FakeOpenWebui.new(chats: [chat('c1')])
      recent(open_webui)
      open_webui.refused = ['jwt-1']

      assert_equal ['c1'], recent(open_webui).map(&:id)
      assert_equal 2, open_webui.exchanged.size
    end

    test 'a user Open WebUI does not know has no chats, and is asked about anew the next time' do
      open_webui = FakeOpenWebui.new(chats: [chat('c1')])
      open_webui.sessions = [nil, Session.new('jwt-1', nil)]

      assert_empty recent(open_webui)
      assert_equal ['c1'], recent(open_webui).map(&:id)
    end

    test "without Open WebUI's client registered the chats are unavailable" do
      ENV['OPENWEBUI_OAUTH_CLIENT_ID'] = 'not-registered'

      assert_raises(DataCycleCore::OpenWebuiService::Error) { recent(FakeOpenWebui.new) }
    end

    test 'the latest five chats show, each with the first line of the answer its shown branch ends with' do
      details = {
        # an answer regenerated twice, of which the user went back to the second: the branch Open WebUI
        # shows ends with a2, not with a3 added last, and a2's tool calls and image do not count
        'regenerated' => history(:a2, u1: ['user', 'Welche Events?', nil], a1: ['assistant', 'Erste Fassung', :u1],
                                      a2: ['assistant', "<details type=\"tool_calls\" done=\"true\">\n<summary>Tool</summary>\n</details>\n![Diagramm](/api/v1/files/1/content)\n\n## **Drei** Einträge `neu`\nZweite Zeile", :u1],
                                      a3: ['assistant', 'Dritte Fassung', :u1]),
        # a question still waiting for its answer leaves the one before
        'waiting' => history(:u2, u1: ['user', 'Hallo', nil], a1: ['assistant', '1. Antwort davor', :u1], u2: ['user', 'Und weiter?', :a1]),
        'unanswered' => history(:u1, u1: ['user', 'Hallo', nil]),
        'parts' => history(:a1, a1: ['assistant', [{ 'type' => 'image_url' }, { 'type' => 'text', 'text' => 'x' * 200 }], nil]),
        'unreadable' => DataCycleCore::OpenWebuiService::Error.new('Open WebUI answered GET /api/v1/chats/unreadable with 500')
      }
      open_webui = FakeOpenWebui.new(chats: [*details.keys, 'sixth'].map { |id| chat(id) }, details:)

      snippets = recent(open_webui).to_h { |item| [item.id, item.snippet] }

      assert_equal({ 'regenerated' => 'Drei Einträge neu', 'waiting' => 'Antwort davor', 'unanswered' => nil, 'parts' => 'x' * 120, 'unreadable' => nil }, snippets)
    end

    # Open WebUI holds the request up to its timeout for each chat it does not answer.
    test 'once the messages of a chat cannot be read, the chats after it are listed without asking for theirs' do
      details = { 'c1' => DataCycleCore::OpenWebuiService::Error.new('Open WebUI is unreachable: execution expired'), 'c2' => history(:a1, a1: ['assistant', 'Antwort', nil]) }
      open_webui = FakeOpenWebui.new(chats: [chat('c1'), chat('c2')], details:)

      assert_equal([['c1', nil], ['c2', nil]], recent(open_webui).map { |item| [item.id, item.snippet] })
      assert_equal ['c1'], open_webui.details_asked
    end
  end
end
