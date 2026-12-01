# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # A forced user filter ('force' in user_filters.yml) restricts every dashboard search of the users
  # its segments name. The dashboard renders it into the search form with all its keys, so a request
  # can repeat it - and a repeated copy stands in for it only while it runs the same query
  # (FilterParamsHashParser#stands_in_for?). A plain user filter the user may turn around.
  class DashboardForcedUserFilterTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    before(:all) do
      @current_user = User.find_by(email: 'tester@datacycle.at')
      @shared = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Forced Filter Shared Artikel' })
      @other = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'Forced Filter Other Artikel' })
    end

    setup do
      sign_in(@current_user)
    end

    def listed_ids
      deferred_results.css('li.grid-item').pluck('id')
    end

    def with_user_filter(definition, force: true)
      previous_user_filters = DataCycleCore.user_filters
      DataCycleCore.user_filters = {
        tmp_forced_filter: {
          'segments' => [{ 'name' => 'DataCycleCore::Abilities::Segments::UsersByRole', 'parameters' => [@current_user.role_name] }],
          'force' => force,
          'scope' => ['backend'],
          'stored_filter' => [definition]
        }
      }
      yield
    ensure
      DataCycleCore.user_filters = previous_user_filters
    end

    def search(filter)
      get root_path, params: { f: { '0' => filter }, language: ['all'] }

      assert_response :success
    end

    def forced_content
      { 'c' => 'uf', 'm' => 'i', 'n' => 'Content_ids', 't' => 'content_ids', 'v' => [@shared.id] }
    end

    def forced_union
      { 'c' => 'uf', 'm' => 'i', 'n' => 'forced_union', 't' => 'union', 'v' => [forced_content] }
    end

    test 'a copy of the forced union as the search form posts it stands in for it' do
      with_user_filter({ 'union' => { 'name' => 'forced_union', 'stored_filter' => [{ 'content_ids' => [@shared.id] }] } }) do
        search(forced_union)

        assert_select '.tag-group.forced_union', count: 1
        assert_equal [@shared.id], listed_ids
      end
    end

    test 'a negated copy of a forced filter does not replace it' do
      with_user_filter({ 'content_ids' => [@shared.id] }) do
        search(forced_content.merge('m' => 'e'))

        assert_empty listed_ids
      end
    end

    test 'a negated copy of a forced union does not replace it' do
      with_user_filter({ 'union' => { 'name' => 'forced_union', 'stored_filter' => [{ 'content_ids' => [@shared.id] }] } }) do
        search(forced_union.merge('m' => 'e'))

        assert_equal [@shared.id], listed_ids
      end
    end

    test 'a copy of a forced union with a negated branch does not replace it' do
      with_user_filter({ 'union' => { 'name' => 'forced_union', 'stored_filter' => [{ 'content_ids' => [@shared.id] }] } }) do
        search(forced_union.merge('v' => [forced_content.merge('m' => 'e')]))

        assert_empty listed_ids
      end
    end

    test 'a plain user filter is turned around by its copy with another method' do
      with_user_filter({ 'content_ids' => [@shared.id] }, force: false) do
        search(forced_content.merge('c' => 'u', 'm' => 'e'))
        ids = listed_ids

        assert_includes ids, @other.id
        assert_not_includes ids, @shared.id
      end
    end

    # The error redirects to a reset, which drops the request's filters but not this one (#53706)
    test 'a forced filter naming no filter method answers the reset with a bad request instead of redirecting again' do
      with_user_filter({ 'no_such_filter' => ['x'] }) do
        get root_path

        assert_redirected_to root_path(reset: true)

        get root_path(reset: true)

        assert_response :bad_request
      end
    end
  end
end
