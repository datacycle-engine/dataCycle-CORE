# frozen_string_literal: true

module DataCycleCore
  class DataLinkMailer < ApplicationMailer
    # Only the receiver's mail carries the link that signs them in. Delivering it enqueues a copy
    # without the link for the creator and DataCycleCore.data_link_bcc, whoever sent it: the backend,
    # the legacy connector's external content form or a project's rake task (#52010).
    after_deliver :deliver_copy_later, if: -> { action_name.in?(['mail_link', 'mail_external_link']) }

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
        from: t('data_link_mailer.from', from: self.class.default[:from], locale: @locale, default: self.class.default[:from]),
        subject: @subject
      )
    end

    # Not even the text file is linked: its url (/data_links/:id/get_text_file) carries the link's id.
    # A self-share (e.g. from an external content form) has no creator to copy, but data_link_bcc
    # still gets it.
    def mail_link_copy(data_link)
      to = data_link.creator.email unless data_link.creator == data_link.receiver
      return if to.nil? && DataCycleCore.data_link_bcc.blank?

      @data_link = data_link
      @user = data_link.creator
      @receiver = data_link.receiver
      @resource = @user
      @locale = @user.ui_locale
      @title = data_link_item_title

      mail(
        to:,
        bcc: DataCycleCore.data_link_bcc,
        from: t('data_link_mailer.from', from: self.class.default[:from], locale: @locale, default: self.class.default[:from]),
        subject: first_available_i18n_t('data_link_mailer.?.copy_subject', @resource.template_namespaces, title: @title, locale: @locale)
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

    private

    def deliver_copy_later
      self.class.mail_link_copy(@data_link).deliver_later
    end

    def data_link_item_title
      if @data_link.item.is_a?(DataCycleCore::WatchList) || @data_link.item.is_a?(DataCycleCore::StoredFilter)
        @title = @data_link.item.try(:name)
      elsif @data_link.item.is_a?(DataCycleCore::Thing)
        I18n.with_locale(@data_link.item.first_available_locale) do
          @title = @data_link.item.try(:title)
        end
      end
    end
  end
end
