# frozen_string_literal: true

module DataCycleCore
  # The asset uploader's save: one content per uploaded file, with the progress reported per file over
  # the BulkCreateChannel. Relies on the including controller's content_params and create_locale.
  module BulkCreateActions
    extend ActiveSupport::Concern

    included do
      before_action :authorize_bulk_create!, only: [:bulk_create]
    end

    # Creates a content of the template for each entry of +thing+. The uploader learns the outcome of
    # each file and of the whole save from the BulkCreateChannel, not from this response.
    def bulk_create
      new_thing_params = params['thing']

      return if new_thing_params.blank?

      item_count = new_thing_params.keys.size
      index = 0
      content_ids = []

      ActionCable.server.broadcast("bulk_create_#{params[:overlay_id]}_#{current_user.id}", { progress: 0, items: item_count })

      new_thing_params.each_value do |thing_params|
        thing_hash = content_params(params[:template], thing_params)

        I18n.with_locale(create_locale(thing_params)) do
          content = DataCycleCore::DataHashService.create_internal_object(params[:template], thing_hash, current_user)
          content_ids << { id: content.id, field_id: thing_params[:uploader_field_id] } if content.try(:id).present?

          ActionCable.server.broadcast("bulk_create_#{params[:overlay_id]}_#{current_user.id}", { progress: index + 1, items: item_count, error: content.try(:errors).full_messages.join(', '), id: content.id, field_id: thing_params[:uploader_field_id] })
        rescue StandardError => e
          ActionCable.server.broadcast("bulk_create_#{params[:overlay_id]}_#{current_user.id}", { progress: index + 1, items: item_count, error: e.message, id: content&.id, field_id: thing_params[:uploader_field_id] })
        ensure
          index += 1
        end
      end

      finished = item_count == content_ids.size

      ActionCable.server.broadcast(
        "bulk_create_#{params[:overlay_id]}_#{current_user.id}",
        {
          created: finished,
          redirect_path: bulk_created_overview_path(bulk_created_before_ids + content_ids.pluck(:id)),
          content_ids:,
          error: finished ? nil : I18n.t('controllers.error.bulk_created', count: item_count - content_ids.size, locale: helpers.active_ui_locale)
        }
      )

      head(:ok)
    rescue StandardError
      finished = item_count == content_ids.size

      ActionCable.server.broadcast(
        "bulk_create_#{params[:overlay_id]}_#{current_user.id}",
        {
          created: finished,
          redirect_path: finished ? root_path : nil,
          content_ids:,
          error: finished ? nil : I18n.t('controllers.error.bulk_created', count: item_count - content_ids.size, locale: helpers.active_ui_locale)
        }
      )
    end

    private

    # bulk_create mirrors create's authorization: a restricted creatable scope (e.g. guest = asset-only)
    # must not be bypassed by posting to bulk_create. Runs as a before_action so a denial returns the
    # standard 403 instead of being swallowed by bulk_create's method-level `rescue StandardError`.
    def authorize_bulk_create!
      template = DataCycleCore::Thing.new(template_name: params[:template])
      authorize!(:create, template, resolve_params(params, false)[:scope])
    end

    # The contents an earlier bulk_create from the same asset uploader saved. The uploader saves the
    # complete files and keeps the others in its dialog (#52687), and sends what it saved so far with
    # each further save, so the overview it redirects to lists every content of that dialog rather
    # than the last batch. Only uuids are taken; the overview still applies the user's own filters.
    #
    # @return [Array<String>]
    def bulk_created_before_ids
      Array.wrap(params[:saved_content_ids]).select { |id| id.is_a?(::String) && id.uuid? }
    end

    # The dashboard listing the contents an asset uploader saved, which it redirects to once its
    # dialog is empty. The uploader decides when; this is sent with every save that saved anything.
    #
    # @param ids [Array<String>] the contents saved from the uploader's dialog so far
    # @return [String, nil] nil without contents: a stored filter with an empty content_ids list
    #   would match every content
    def bulk_created_overview_path(ids)
      return if ids.blank?

      stored_filter = DataCycleCore::StoredFilter.create!(
        user: current_user,
        language: ['all'],
        parameters: [{ content_ids: ids }]
      )

      root_path(stored_filter: stored_filter.id)
    end
  end
end
