# frozen_string_literal: true

# [#52043] Data links no longer sign their receiver in. Every receiver who opened a still valid link
# in the past month learns that they have to sign in with a password from now on, not only guests:
# auto_login also signed in super_admins (through manage) and the roles projects granted it to, and
# a download link signed in its receiver whatever their role.
#
# Production only: staging delivers mail like production, so a staging copy of real data would mail
# real people.
class MailDataLinkReceiversAboutLogin < ActiveRecord::Migration[8.0]
  def up
    return unless Rails.env.production?

    recently_opened_links.group_by(&:receiver).each do |receiver, data_links|
      next unless receiver.recoverable?

      DataCycleCore::DataLinkMailer.mail_login_required(receiver, data_links.map(&:id)).deliver_later
    end
  end

  def down
  end

  private

  def recently_opened_links
    DataCycleCore::DataLink.valid
      .where(seen_at: 1.month.ago..)
      .joins(:receiver)
      .where(users: { deleted_at: nil })
      .includes(:receiver)
      .order(seen_at: :desc)
  end
end
