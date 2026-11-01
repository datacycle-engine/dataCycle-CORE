# frozen_string_literal: true

module DataCycleCore
  class DataLink < ApplicationRecord
    after_commit :set_release_status, on: [:create, :update], if: -> { permissions == 'write' }
    after_create_commit :invite_receiver_to_set_password

    belongs_to :item, polymorphic: true, optional: false
    belongs_to :data_link_content_item, foreign_key: 'data_link_id'
    belongs_to :collection, -> { where(data_links: { item_type: 'DataCycleCore::Collection' }) }, foreign_key: :item_id
    belongs_to :watch_list, -> { where(type: 'DataCycleCore::WatchList', data_links: { item_type: 'DataCycleCore::Collection' }) }, foreign_key: :item_id
    belongs_to :stored_filter, -> { where(type: 'DataCycleCore::StoredFilter', data_links: { item_type: 'DataCycleCore::Collection' }) }, foreign_key: :item_id
    belongs_to :thing, -> { where(data_links: { item_type: 'DataCycleCore::Thing' }) }, foreign_key: :item_id

    belongs_to :creator, class_name: :User
    belongs_to :receiver, class_name: :User

    belongs_to :text_file, foreign_key: :asset_id

    scope :by_creator, ->(creators) { where(creator_id: user_id_from_creators(creators)) }
    scope :by_receiver, ->(receivers) { where(receiver_id: user_id_from_creators(receivers)) }
    scope :valid, -> { where('(data_links.valid_from IS NULL OR data_links.valid_from <= :d) AND (data_links.valid_until IS NULL OR data_links.valid_until >= :d)', d: Time.zone.now.round) }
    scope :readable, -> { where(permissions: ['read', 'write']) }
    scope :writable, -> { where(permissions: 'write') }
    scope :thing_links, -> { where(item_type: 'DataCycleCore::Thing') }

    PERMISSIONS = { read: 'read', write: 'write', download: 'download' }.freeze
    validates :permissions, inclusion: { in: PERMISSIONS.values }

    def writable?
      permissions == 'write'
    end

    def readable?
      permissions == 'read'
    end

    def downloadable?
      permissions == 'download'
    end

    def is_valid?
      now = Time.zone.now.round
      (valid_from.nil? || valid_from <= now) && (valid_until.nil? || valid_until >= now)
    end

    def self.valid_stored_filters
      DataCycleCore::StoredFilter.where(id: where(item_type: 'DataCycleCore::Collection').valid.pluck(:item_id))
    end

    def self.user_id_from_creators(users)
      case users
      when ActiveRecord::Relation
        users.select(:id)
      when ActiveRecord::Base
        users.id
      else
        Array.wrap(users)
      end
    end

    def self.allowed_permissions(item, user)
      permissions = ['read']

      permissions << 'write' if user.can?(:create_editable_links, DataCycleCore::DataLink) &&
                                !item.is_a?(DataCycleCore::StoredFilter) &&
                                (
                                  (
                                    item.is_a?(DataCycleCore::WatchList) &&
                                    item.try(:things)&.all? { |thing| user.can?(:edit, thing) } &&
                                    user.can?(:add_item, item)
                                  ) ||
                                  user.can?(:edit, item)
                                )

      permissions.unshift('download') if (
        item.is_a?(DataCycleCore::WatchList) && user.can?(:download_zip, item)
      ) || (
        item.is_a?(DataCycleCore::Thing) && user.can?(:download, item)
      )

      permissions
    end

    private

    # A receiver created for a link only has a random password, and the link no longer signs them in.
    # This runs for every link, not only mailed ones: a link saved without sending it can still reach
    # its receiver through the copy button.
    def invite_receiver_to_set_password
      receiver.invite_to_set_password
    end

    def set_release_status
      creator.subscriptions.find_or_create_by(subscribable_id: item.id, subscribable_type: item.class.base_class.name) if item.is_a?(DataCycleCore::Thing) && creator != receiver

      release_partner_stage_id = DataCycleCore::Feature::Releasable.stage_concept_id('partner')

      if item.is_a?(DataCycleCore::Thing) && DataCycleCore::Feature::Releasable.allowed?(item) && release_partner_stage_id.present? && !item.release_status_id&.pluck(:id)&.include?(release_partner_stage_id)
        I18n.with_locale(item.first_available_locale) do
          item.set_data_hash(data_hash: { DataCycleCore::Feature::Releasable.allowed_attribute_keys(item).first => [release_partner_stage_id] }, current_user: creator)
        end
      elsif item.is_a?(DataCycleCore::WatchList) && release_partner_stage_id.present?
        item.things.includes(:concepts, :translations).find_each do |content|
          next unless DataCycleCore::Feature::Releasable.allowed?(content) && !content.release_status_id&.pluck(:id)&.include?(release_partner_stage_id)

          I18n.with_locale(content.first_available_locale) do
            content.set_data_hash(data_hash: { DataCycleCore::Feature::Releasable.allowed_attribute_keys(content).first => [release_partner_stage_id] }, current_user: creator)
          end
        end
      end
    end
  end
end
