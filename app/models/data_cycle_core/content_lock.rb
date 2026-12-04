# frozen_string_literal: true

module DataCycleCore
  class ContentLock < DataCycleCore::Activity
    include DataCycleCore::Common::Routing
    include ActionView::Helpers::DateHelper
    include ActionView::Helpers::TagHelper
    include ActionView::Helpers::TranslationHelper

    # what the signature of a lock token is for, so no other signed message passes for one
    TOKEN_PURPOSE = :content_lock

    after_create_commit :create_locks
    after_update_commit :update_locks
    after_destroy_commit :remove_locks

    class << self
      # The token the editor's page renews and releases +locks+ with, valid for one lock length.
      # Signed for this purpose alone, it signs nobody in: until #53956 it was a JWT naming its
      # user, and ApiTokenStrategy took it for a login.
      #
      # @param locks [ContentLock, Array<ContentLock>, ActiveRecord::Relation, nil]
      # @return [String]
      def token_for(locks)
        token_verifier.generate(Array.wrap(locks).map(&:id), purpose: TOKEN_PURPOSE, expires_in: DataCycleCore::Feature::ContentLock.lock_length.seconds)
      end

      # @param token [String, nil] a token of ::token_for
      # @return [ActiveRecord::Relation] the locks it names, none for a forged or expired token
      def from_token(token)
        lock_ids = token_verifier.verified(token.to_s, purpose: TOKEN_PURPOSE)
        return none if lock_ids.blank?

        where(id: lock_ids)
      end

      private

      def token_verifier
        Rails.application.message_verifier(TOKEN_PURPOSE)
      end
    end

    def locked_for
      (updated_at + DataCycleCore::Feature::ContentLock.lock_length.seconds - Time.zone.now).round
    end

    def locked_until
      updated_at&.utc&.+(DataCycleCore::Feature::ContentLock.lock_length.seconds)
    end

    private

    def create_locks
      ActionCable.server.broadcast(
        "content_lock_#{activitiable.id}",
        {
          locked_until: locked_until&.to_i,
          create: true,
          button_text: tag.span(tag.br + tag.br + tag.i(t('common.content_locked_with_name_html', user: user&.full_name, data: distance_of_time_in_words(locked_for), name: I18n.with_locale(activitiable&.first_available_locale) { activitiable.try(:title) }, locale: DataCycleCore.ui_locales.first)), id: "content-lock-#{id}", class: 'content-locked-text'),
          user_id: user.id,
          lock_id: id
        }
      )

      activitiable.watch_lists.pluck(:id).each do |watch_list_id|
        ActionCable.server.broadcast(
          "content_lock_#{watch_list_id}",
          {
            locked_until: locked_until&.to_i,
            create: true,
            button_text: tag.span(tag.br + tag.br + tag.i(t('common.content_locked_with_name_html', user: user&.full_name, data: distance_of_time_in_words(locked_for), name: I18n.with_locale(activitiable&.first_available_locale) { activitiable.try(:title) }, locale: DataCycleCore.ui_locales.first)), id: "content-lock-#{id}", class: 'content-locked-text'),
            user_id: user.id,
            lock_id: id
          }
        )
      end
    end

    # Everyone who may see the content hears this, so the renewed lock token goes back to the editor
    # alone, in ContentLocksController#update's answer.
    def update_locks
      return if activitiable.nil?

      ActionCable.server.broadcast("content_lock_#{activitiable.id}", { locked_until: updated_at&.utc&.+(DataCycleCore::Feature::ContentLock.lock_length.seconds)&.to_i, user_id: user.id, lock_id: id })

      activitiable.watch_lists.pluck(:id).each do |watch_list_id|
        ActionCable.server.broadcast("content_lock_#{watch_list_id}", { locked_until: updated_at&.utc&.+(DataCycleCore::Feature::ContentLock.lock_length.seconds)&.to_i, user_id: user.id, lock_id: id })
      end
    end

    def remove_locks
      ActionCable.server.broadcast("content_lock_#{activitiable.id}", { remove_lock: true, user_id: user.id, lock_id: id })

      activitiable.watch_lists.pluck(:id).each do |watch_list_id|
        ActionCable.server.broadcast("content_lock_#{watch_list_id}", { remove_lock: true, user_id: user.id, lock_id: id })
      end
    end
  end
end
