# frozen_string_literal: true

module DataCycleCore
  class ContentLocksController < ApplicationController
    # navigator.sendBeacon releases the locks without a CSRF token: the lock token stands in for one
    skip_before_action :verify_authenticity_token

    def update
      content_locks = own_content_locks
      return head :no_content if content_locks.empty?

      content_locks.each(&:touch)

      render json: {
        lock_token: DataCycleCore::ContentLock.token_for(content_locks),
        locks: content_locks.to_h { |lock| [lock.id, lock.locked_until.to_i] }
      }
    end

    def destroy
      own_content_locks.each(&:destroy)

      head :no_content
    end

    private

    # The locks the lock_token param names, none unless all of them are current_user's. The param
    # is not called token, which ApiTokenStrategy would take for a login.
    def own_content_locks
      content_locks = DataCycleCore::ContentLock.from_token(params[:lock_token]).to_a
      return [] unless content_locks.all? { |lock| lock.user_id == current_user.id }

      content_locks
    end
  end
end
