# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # A request names the method each of its filters runs on the query (#53706). A value that would
  # run as Ruby raises a RuntimeError of its own, which no assertion here expects.
  class FilterMethodAllowlistTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    RUBY = "raise 'ran as ruby'"

    before(:all) do
      @routes = Engine.routes
    end

    setup do
      @current_user = DataCycleCore::User.find_by(email: 'tester@datacycle.at')
      sign_in(@current_user)
    end

    test 'the dashboard drops a filter that names no filter method, and saves the search without it' do
      get root_path, params: {
        f: {
          '0' => { 'c' => 'a', 't' => 'instance_eval', 'v' => RUBY },
          '1' => { 'c' => 'a', 't' => 'where', 'v' => '1=1' },
          '2' => { 'c' => 'a', 'n' => 'Suche', 't' => 'fulltext_search', 'v' => 'Allowlist Probe' }
        },
        language: ['all']
      }

      assert_response :success

      saved_types = DataCycleCore::StoredFilter.where(user_id: @current_user.id).order(created_at: :desc).first.parameters.pluck('t')

      assert_includes saved_types, 'fulltext_search'
      assert_not_includes saved_types, 'instance_eval'
      assert_not_includes saved_types, 'where'

      post root_path(format: :json), xhr: true, params: { f: { '0' => { 't' => 'instance_eval', 'v' => RUBY } }, language: ['all'] }

      assert_response :success
    end

    test 'the dashboard answers a filter that names a method in q or n that is no filter with a bad request' do
      post root_path(format: :json), xhr: true, params: { f: { '0' => { 'c' => 'a', 't' => 'boolean', 'n' => 'instance_eval', 'v' => RUBY } }, language: ['all'] }

      assert_response :bad_request
    end

    test 'the dashboard answers a filter that names similar_to in q or n with a bad request' do
      built = []

      DataCycleCore::EmbeddingSimilarity.stub(:build, lambda { |v|
        built << v
        nil
      }) do
        post root_path(format: :json), xhr: true, params: {
          f: { '0' => { 'c' => 'a', 't' => 'boolean', 'n' => 'similar_to', 'v' => { 'thing' => SecureRandom.uuid, 'limit' => '100000' } } },
          language: ['all']
        }
      end

      assert_response :bad_request
      assert_empty built
    end

    test 'the object browser answers a definition that names no filter method with a bad request' do
      post object_browser_show_path, xhr: true, as: :json, params: {
        definition: { type: 'linked', template_name: 'Bild', stored_filter: [{ 'instance_eval' => RUBY }] },
        key: 'thing[datahash][image]',
        locale: 'de',
        objects: [],
        page: 1,
        per: 25
      }

      assert_response :bad_request
    end
  end
end
