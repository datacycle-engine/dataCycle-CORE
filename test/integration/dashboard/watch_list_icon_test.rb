# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The bookmark icon of a dashboard tile marks its content by the watch lists the viewer may access
  # (WatchList.memberships_for), asked once for all tiles of the page.
  class DashboardWatchListIconTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    before(:all) do
      @current_user = User.find_by(email: 'tester@datacycle.at')
      @admin = User.find_by(email: 'admin@datacycle.at')
      @in_own_list = create_article('Watch List Icon eigener Merkzettel')
      @in_foreign_list = create_article('Watch List Icon fremder Merkzettel')
      DataCycleCore::WatchList.create!(full_path: 'Watch List Icon eigen', user: @current_user).things << @in_own_list
      DataCycleCore::WatchList.create!(full_path: 'Watch List Icon fremd', user: @admin).things << @in_foreign_list
    end

    setup do
      sign_in(@current_user)
    end

    test 'tiles are marked by the lists the viewer may access, in one query for the page' do
      tiles = nil
      assert_queries_match(/FROM "watch_list_data_hashes"/, count: 1) { tiles = search }

      assert_select tiles, "a[data-toggle='watch-lists-#{@in_own_list.id}'] i.fa-bookmark"
      assert_select tiles, "a[data-toggle='watch-lists-#{@in_foreign_list.id}'] i.fa-bookmark-o"
    end

    # #53444: checked list by list, every list the viewer could not see cost the page queries of its
    # own, and a search on PIA, whose AI agent had created 24,000 lists, up to 33 seconds
    test 'the page asks as often however many lists the viewer cannot see hold a content' do
      search
      before = collection_queries { search }
      3.times { |i| DataCycleCore::WatchList.create!(full_path: "Watch List Icon fremd #{i}", user: @admin).things << @in_foreign_list }

      assert_equal(before, collection_queries { search })
    end

    private

    def create_article(name)
      DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: }, prevent_history: true)
    end

    def search
      get root_path, params: { f: { '0' => { 'c' => 'a', 'm' => 'i', 'n' => 'Content_ids', 't' => 'content_ids', 'v' => [@in_own_list.id, @in_foreign_list.id] } }, language: ['all'] }

      assert_response :success
      deferred_results
    end

    def collection_queries(&)
      queries = 0
      count = ->(*, payload) { queries += 1 if payload[:sql].include?('collection') }
      ActiveSupport::Notifications.subscribed(count, 'sql.active_record', &)
      queries
    end
  end
end
