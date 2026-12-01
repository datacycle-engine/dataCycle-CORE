# frozen_string_literal: true

module DataCycleCore
  # The diff view: the values of a content, marked with their changes against another content or version.
  module ContentDiffActions
    extend ActiveSupport::Concern

    # Compares the content id with the content source_id, in a locale both of them have if there is one.
    def compare
      @content = DataCycleCore::Thing.includes(:concepts).find(params[:id])
      authorize! :show, @content

      redirect_back_or_to(root_path, alert: (I18n.t 'controllers.error.no_source', locale: helpers.active_ui_locale)) && return if source_params.blank?

      @diff_source = DataCycleCore::Thing.find(source_params[:source_id])

      redirect_back_or_to(root_path) && return if @diff_source.nil? || @content.nil?

      @source_locale = @diff_source.first_available_locale(@content.translated_locales)

      I18n.with_locale(@source_locale) do
        @target_locale = @content.first_available_locale
        @diff_schema = diff_by_attribute(@diff_source, @content, @target_locale)

        mark_translatable_changes_irrelevant(@diff_schema, @content) if @source_locale.to_s != @target_locale.to_s

        render
      rescue StandardError, SystemStackError => e
        Rails.error.report(e, handled: true)
        redirect_back_or_to(root_path, alert: I18n.t('controllers.error.diff_failed', locale: helpers.active_ui_locale)) && return
      end
    end

    # Compares the content or version id with the version history_id, each in the locale it was last updated in.
    def history
      @content = DataCycleCore::Thing.find_by(id: params[:id]) || DataCycleCore::Thing::History.find_by(id: params[:id])
      @diff_source = DataCycleCore::Thing.find_by(id: params[:history_id]) || DataCycleCore::Thing::History.find_by(id: params[:history_id])

      raise ActiveRecord::RecordNotFound if @content.nil? || @diff_source.nil?

      authorize! :history, @content

      @source_locale = @diff_source.first_available_locale(@diff_source.last_updated_locale)

      I18n.with_locale(@source_locale) do
        @target_locale = @content.first_available_locale(@content.last_updated_locale)
        @diff_schema = diff_by_attribute(@diff_source, @content, @target_locale)

        mark_translatable_changes_irrelevant(@diff_schema, @content) if @source_locale.to_s != @target_locale.to_s

        render
      rescue StandardError, SystemStackError => e
        Rails.error.report(e, handled: true)
        redirect_back_or_to(root_path, alert: I18n.t('controllers.error.diff_failed', locale: helpers.active_ui_locale), allow_other_host: false) && return
      end
    end

    private

    # Diffs each attribute of the source on its own: one that raises is marked not comparable ('!')
    # and reported, and the others keep their changes. MasterData::Differs::Object itself stays
    # strict, as saving and the duplicate check rely on its errors. An embedded diff is a list of
    # changes, so its mark is [['!', nil]], see #mark_translatable_changes_irrelevant.
    #
    # @param source [DataCycleCore::Thing, DataCycleCore::Thing::History] read in the current locale
    # @param target [DataCycleCore::Thing, DataCycleCore::Thing::History] read in target_locale
    # @param target_locale [String, Symbol]
    # @return [Hash{String => Array, Hash}] the changes by attribute, as MasterData::DiffData#diff_hash has them
    def diff_by_attribute(source, target, target_locale)
      source.property_definitions.each_with_object({}) do |(key, definition), diff_schema|
        source_hash = attribute_data_hash(source, key)
        target_hash = I18n.with_locale(target_locale) { attribute_data_hash(target, key) }
        change = DataCycleCore::MasterData::Differs::Object.new(source_hash, target_hash, { key => definition }).diff_hash[key]

        diff_schema[key] = change if change.present?
      rescue StandardError, SystemStackError => e
        Rails.error.report(e, handled: true, context: { attribute: key })
        diff_schema[key] = key.in?(source.embedded_property_names) ? [['!', nil]] : ['!', nil]
      end
    end

    # @return [Hash{String => Object}] the attribute as Content#to_h has it, empty where to_h leaves it out
    def attribute_data_hash(content, key)
      return {} if content.virtual_property?(key)

      content.to_h_partial([key])
    end

    # Across two locales a translatable value is compared with its translation, so its changes are
    # marked irrelevant ('0'). An embedded diff is a list of changes led by their mode, e.g.
    # [['+', [id]], ['<', id, 1, 0]], that HistoryHelper#changes_by_mode iterates - a plain
    # ['0', nil] would raise there.
    def mark_translatable_changes_irrelevant(diff_schema, content)
      content.translatable_property_names.each do |key|
        diff_schema[key] =
          if key.in?(content.embedded_property_names)
            diff_schema[key].presence&.map { |_mode, *change| ['0', *change] } || [['0', nil]]
          else
            ['0', nil]
          end
      end
    end
  end
end
