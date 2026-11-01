# frozen_string_literal: true

module DataCycleCore
  class DataLinkMailer < ApplicationMailer
    helper_method :data_link_item_title

    def mail_link(data_link, url)
      @data_link ||= data_link
      @user ||= @data_link.creator
      @receiver ||= @data_link.receiver
      @resource ||= @receiver
      @locale ||= @data_link.locale.presence || @receiver.ui_locale
      @title ||= data_link_item_title
      @url ||= url
      @subject ||= first_available_i18n_t('data_link_mailer.?.send_subject', @resource.template_namespaces, title: @title, locale: @locale)

      mail(
        template_name: first_existing_action_template(@resource.template_namespaces),
        to: @receiver.email,
        cc: @user.email,
        bcc: DataCycleCore.data_link_bcc,
        from: t('data_link_mailer.from', from: self.class.default[:from], locale: @locale, default: self.class.default[:from]),
        subject: @subject
      )
    end

    def mail_external_link(data_link, url, instructions_url = nil, receiver_attributes = {})
      @instructions_url = instructions_url
      @data_link = data_link
      @user = @data_link.creator
      @receiver = @data_link.receiver
      @receiver.attributes = receiver_attributes
      @resource = @receiver
      @locale = @data_link.locale.presence || @receiver.ui_locale
      @title = data_link_item_title
      @url = url

      mail_link(data_link, url)
    end

    # tells a receiver that the links they opened no longer sign them in
    # (db/data_migrate/20260929120000_mail_data_link_receivers_about_login.rb)
    def mail_login_required(receiver, data_link_ids)
      @resource = receiver
      @locale = receiver.ui_locale
      @data_links = DataCycleCore::DataLink.includes(:item, :creator, :receiver).in_order_of(:id, data_link_ids)

      mail(
        to: receiver.email,
        from: t('data_link_mailer.from', from: self.class.default[:from], locale: @locale, default: self.class.default[:from]),
        subject: t('data_link_mailer.login_required.subject', locale: @locale)
      )
    end

    private

    def data_link_item_title(data_link = @data_link)
      item = data_link.item

      if item.is_a?(DataCycleCore::WatchList) || item.is_a?(DataCycleCore::StoredFilter)
        item.try(:name)
      elsif item.is_a?(DataCycleCore::Thing)
        I18n.with_locale(item.first_available_locale) { item.try(:title) }
      end
    end
  end
end
