# frozen_string_literal: true

module DataCycleCore
  module ExternalConnectionsConcern
    extend ActiveSupport::Concern

    def switch_primary_external_system
      @content = DataCycleCore::Thing.find(switch_system_params[:id])

      authorize! :switch_primary_external_system, @content

      @external_sync = @content.external_system_syncs.find(switch_system_params[:external_system_sync_id])

      begin
        @content.switch_primary_external_system(@external_sync)
        flash[:success] = I18n.t('content_external_data.primary_system_switched', locale: helpers.active_ui_locale)
      rescue ActiveRecord::RecordNotUnique
        # #33550: the switch drops this content's own syncs that would collide, so what remains is
        # another content holding this (system, key) as its primary origin
        # (index_ess_on_primary_external_system_key -> `existing` found), or a concurrent switch or
        # import of this content, which gets the generic conflict message (and no broken link).
        existing = DataCycleCore::Thing.with_primary_external_origin(@external_sync.external_system_id, @external_sync.external_key).first
        flash[:error] = if existing
                          I18n.t('content_external_data.duplicate_record_html', url: thing_path(existing), locale: helpers.active_ui_locale)
                        else
                          I18n.t('content_external_data.primary_system_switch_conflict', locale: helpers.active_ui_locale)
                        end
      end

      respond_to do |format|
        format.html { redirect_back_or_to(root_path) }
        format.json { render json: { html: render_to_string(formats: [:html], layout: false, partial: 'data_cycle_core/contents/external_connections', locals: { content: @content.reload }).strip, **flash.discard.to_h } }
      end
    end

    def demote_primary_external_system
      @content = DataCycleCore::Thing.find(switch_system_params[:id])

      authorize! :demote_primary_external_system, @content

      begin
        @content.demote_primary_external_system(current_user)
        flash[:success] = I18n.t('external_connections.demote_to_sync.success', locale: helpers.active_ui_locale)
      rescue DataCycleCore::Error::Asset::RemoteFileDownloadError, ActiveRecord::RecordInvalid => e
        flash[:error] = I18n.t('external_connections.demote_to_sync.download_error', error: e.message, locale: helpers.active_ui_locale)
      end

      respond_to do |format|
        format.html { redirect_back_or_to(root_path) }
        format.json { render json: { html: render_to_string(formats: [:html], layout: false, partial: 'data_cycle_core/contents/external_connections', locals: { content: @content }).strip, **flash.discard.to_h } }
      end
    end

    def remove_external_connection
      @content = DataCycleCore::Thing.find(params[:id])

      authorize! :remove_external_connection, @content

      if switch_system_params[:external_system_sync_id].present?
        @content.external_system_syncs.find_by(id: switch_system_params[:external_system_sync_id])&.destroy
      else
        # #33550: clearing the primary origin = removing the primary sync
        @content.primary_external_system_sync&.destroy
        @content.clear_mongo_source
      end

      @content.invalidate_self

      flash.now[:success] = I18n.t('external_connections.remove_external_system_sync.success', locale: helpers.active_ui_locale)

      respond_to do |format|
        format.html { redirect_back_or_to(root_path, notice: flash[:success]) }
        format.json { render json: { html: render_to_string(formats: [:html], layout: false, partial: 'data_cycle_core/contents/external_connections', locals: { content: @content }).strip, **flash.discard.to_h } }
      end
    end

    private

    def switch_system_params
      params.permit(:id, :external_system_sync_id)
    end
  end
end
