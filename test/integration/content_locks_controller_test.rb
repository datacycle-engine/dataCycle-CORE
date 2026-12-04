# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ContentLocksControllerTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    include ActionCable::TestHelper

    delegate :token_for, to: 'DataCycleCore::ContentLock'

    before(:all) do
      @current_user = User.find_by(email: 'tester@datacycle.at')
      @other_user = User.find_by(email: 'guest@datacycle.at')
      @thing = DataCycleCore::TestPreparations.create_content(
        template_name: 'Artikel',
        data_hash: { 'name' => 'content lock target' }
      )
    end

    setup do
      sign_in(@current_user)
    end

    # reloaded, so updated_at carries the database's microseconds rather than Ruby's nanoseconds
    def create_lock(user)
      DataCycleCore::ContentLock.create!(user:, activitiable: @thing, activity_type: 'content_lock').reload
    end

    test 'update touches locks owned by current_user and answers with their token and expiry' do
      lock = create_lock(@current_user)
      original = lock.updated_at

      travel 2.seconds do
        patch content_locks_path, params: { lock_token: token_for(lock) }
      end

      assert_response :ok
      assert_operator lock.reload.updated_at, :>, original
      assert_equal({ lock.id => lock.locked_until.to_i }, response.parsed_body['locks'])
      assert_equal [lock.id], DataCycleCore::ContentLock.from_token(response.parsed_body['lock_token']).ids
    end

    test 'update with an invalid token is a silent no-op' do
      patch content_locks_path, params: { lock_token: 'not-a-valid-token' }

      assert_response :no_content
    end

    test 'update with an expired token is a silent no-op' do
      lock = create_lock(@current_user)
      lock_token = token_for(lock)
      original = lock.updated_at

      travel DataCycleCore::Feature::ContentLock.lock_length.seconds + 1.second do
        patch content_locks_path, params: { lock_token: }
      end

      assert_response :no_content
      assert_equal original, lock.reload.updated_at
    end

    test 'update leaves locks owned by another user untouched' do
      lock = create_lock(@other_user)
      original = lock.updated_at

      patch content_locks_path, params: { lock_token: token_for(lock) }

      assert_response :no_content
      assert_equal original, lock.reload.updated_at
    end

    test 'destroy removes locks owned by current_user' do
      lock = create_lock(@current_user)

      post content_locks_path, params: { lock_token: token_for(lock) }

      assert_response :no_content
      assert_not DataCycleCore::ContentLock.exists?(lock.id)
    end

    test 'destroy with blank token is a silent no-op' do
      post content_locks_path, params: { lock_token: '' }

      assert_response :no_content
    end

    test 'destroy leaves locks owned by another user in place' do
      lock = create_lock(@other_user)

      post content_locks_path, params: { lock_token: token_for(lock) }

      assert_response :no_content
      assert DataCycleCore::ContentLock.exists?(lock.id)
    end

    test 'a renewed lock tells everyone who sees the content its expiry, but no token' do
      lock = create_lock(@current_user)

      broadcasts = capture_broadcasts("content_lock_#{@thing.id}") { lock.touch }

      assert_equal [{ 'locked_until' => lock.locked_until.to_i, 'user_id' => @current_user.id, 'lock_id' => lock.id }], broadcasts
    end

    test 'a lock token signs nobody in' do
      lock = create_lock(@current_user)
      lock_token = token_for(lock)
      original = lock.updated_at
      sign_out :user

      patch content_locks_path, params: { lock_token:, token: lock_token }

      assert_response :unauthorized
      assert_equal original, lock.reload.updated_at

      get api_v4_authentication_check_credentials_path, headers: { Authorization: "Bearer #{lock_token}" }

      assert_response :unauthorized
    end

    test 'a lock token in the JWT format of before the fix signs nobody in' do
      lock = create_lock(@current_user)
      jwt = DataCycleCore::JsonWebToken.encode(payload: { user_id: @current_user.id, lock_ids: [lock.id] }, exp: 1.hour.from_now).token
      sign_out :user

      get api_v4_authentication_check_credentials_path, params: { token: jwt }

      assert_response :unauthorized

      get api_v4_authentication_check_credentials_path, headers: { Authorization: "Bearer #{jwt}" }

      assert_response :unauthorized
    end
  end
end
