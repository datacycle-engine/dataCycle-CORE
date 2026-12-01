# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ThingHistoryTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    before(:all) do
      @routes = Engine.routes
      @current_user = User.find_by(email: 'tester@datacycle.at')
      @content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'TestArtikel' })
      @organization = DataCycleCore::TestPreparations.create_content(template_name: 'Organization', data_hash: { name: 'TestOrganization' })
    end

    setup do
      sign_in(@current_user)
    end

    test 'restore version from history' do
      @content.set_data_hash(data_hash: {
        name: 'update name 1'
      }.deep_stringify_keys, partial_update: true)

      assert_equal 'update name 1', @content.name

      history_entry = @content.histories.first
      history_date = (history_entry.try(:history_valid)&.first || history_entry.try(:updated_at))&.in_time_zone
      history_date_string = I18n.l(history_date, locale: DataCycleCore.ui_locales.first, format: :history) if history_date.present?

      post restore_history_version_thing_path(id: @content.id, history_id: history_entry.id)

      assert_redirected_to thing_path(@content)
      assert_equal I18n.t('history.restore.version.restored', locale: DataCycleCore.ui_locales.first, date: history_date_string), flash[:success]

      assert_equal 'TestArtikel', @content.reload.name
    end

    test 'restore version from history with translated content' do
      @organization.set_data_hash_with_translations(data_hash: {
        translations: {
          de: { name: 'update de 1' },
          en: { name: 'update en 1' }
        }
      }.deep_stringify_keys, partial_update: true)

      assert_equal 'update de 1', I18n.with_locale(:de) { @organization.name }
      assert_equal 'update en 1', I18n.with_locale(:en) { @organization.name }

      history_entry = @organization.histories.last

      history_date = I18n.with_locale(:de) { (history_entry.try(:history_valid)&.first || history_entry.try(:updated_at))&.in_time_zone }
      history_date_string = I18n.l(history_date, locale: DataCycleCore.ui_locales.first, format: :history) if history_date.present?

      post restore_history_version_thing_path(id: @organization.id, history_id: history_entry.id)

      assert_redirected_to thing_path(@organization)
      assert_equal I18n.t('history.restore.version.restored', locale: DataCycleCore.ui_locales.first, date: history_date_string), flash[:success]

      assert_equal 'TestOrganization', I18n.with_locale(:de) { @organization.reload.name }
      assert_equal 'update en 1', I18n.with_locale(:en) { @organization.reload.name }
    end

    test 'history header offers the open all and close all buttons of the edit header' do
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: 'TestArtikel toggle all' })
      content.set_data_hash(data_hash: { name: 'TestArtikel toggle all changed' }, partial_update: true)

      get history_thing_path(content, history_id: content.histories.first.id)

      assert_response :success
      assert_select '.edit-header-functions > ul > li.accordion-child-buttons' do
        assert_select '.accordion-close-all', 1
        assert_select '.accordion-open-all', 1
      end
    end

    # Redmine #26450: one attribute that cannot be compared no longer fails the whole page.
    # A string viewer renders the mark without raising, so only the mark check shows the hint here;
    # a classification viewer would raise on it and fall back to the same hint.
    test 'history marks an attribute whose diff raises as not comparable' do
      content = create_content('Artikel', { name: 'HistoryDiffRaisesArtikel', alternative_headline: 'HistoryDiffRaisesHeadline' })
      content.set_data_hash(data_hash: { 'name' => 'HistoryDiffRaisesArtikel 2', 'alternative_headline' => 'HistoryDiffRaisesHeadline 2' }, partial_update: true)

      with_diff_raising_for('alternative_headline') do
        assert_error_reported(RuntimeError) { get history_thing_path(content, history_id: content.histories.first.id) }
      end

      assert_response :success
      assert_select '.detail-type.name.has-changes.edit', text: /HistoryDiffRaisesArtikel/
      assert_select '.detail-type.alternative_headline.has-changes.not-comparable', text: /#{I18n.t('history.not_comparable', locale: DataCycleCore.ui_locales.first)}/
      assert_select '.detail-type.alternative_headline', text: /HistoryDiffRaisesHeadline/, count: 0
    end

    test 'history marks a grouped attribute whose diff raises as not comparable and keeps the rest of its group' do
      author = create_content('Organization', { name: 'HistoryGroupAuthor' })
      publisher = create_content('Organization', { name: 'HistoryGroupPublisher' })
      content = create_content('Tour', { name: 'HistoryGroupTour', author: [author.id], sd_publisher: [publisher.id] })
      content.set_data_hash(data_hash: { 'name' => 'HistoryGroupTour 2', 'sd_publisher' => [author.id] }, partial_update: true)

      # author and sd_publisher share the attribute group copyright_attributes
      reports = with_diff_raising_for('author') do
        capture_error_reports { get history_thing_path(content, history_id: content.histories.first.id) }
      end

      assert_response :success
      assert_equal(['author differ failed'], reports.map { |report| report.error.message })
      assert_select '.attribute-group.copyright_attributes' do
        assert_select '.detail-type.author.has-changes.not-comparable', text: /#{I18n.t('history.not_comparable', locale: DataCycleCore.ui_locales.first)}/
        assert_select '.detail-type.sd_publisher.has-changes.edit'
      end
    end

    test 'history shows an attribute whose viewer raises as not comparable' do
      content = create_content('Artikel', { name: 'HistoryViewerRaisesArtikel' })
      content.set_data_hash(data_hash: { 'name' => 'HistoryViewerRaisesArtikel 2' }, partial_update: true)

      # the viewer's options carry the value, those of the permission check before it do not
      options_new = DataCycleCore::DataAttributeOptions.method(:new)
      raising_for_tags = lambda do |**args|
        raise 'tags viewer failed' if args[:key] == 'tags' && args.key?(:value)

        options_new.call(**args)
      end

      DataCycleCore::DataAttributeOptions.stub(:new, raising_for_tags) do
        assert_error_reported(RuntimeError) { get history_thing_path(content, history_id: content.histories.first.id) }
      end

      assert_response :success
      assert_select '.detail-type.name.has-changes.edit', text: /HistoryViewerRaisesArtikel/
      assert_select '.detail-type.tags.has-changes.not-comparable', text: /#{I18n.t('history.not_comparable', locale: DataCycleCore.ui_locales.first)}/
    end

    test 'history reports an error outside the attributes and redirects with an alert' do
      content = create_content('Artikel', { name: 'HistoryHeaderRaisesArtikel' })
      content.set_data_hash(data_hash: { 'name' => 'HistoryHeaderRaisesArtikel 2' }, partial_update: true)
      history = content.histories.first
      history.define_singleton_method(:translated_template_name) { |*| raise 'header failed' }

      DataCycleCore::Thing::History.stub(:find_by, history) do
        assert_error_reported(ActionView::Template::Error) do
          get history_thing_path(content, history_id: history.id), headers: { referer: thing_path(content) }
        end
      end

      assert_redirected_to thing_path(content)
      assert_equal I18n.t('controllers.error.diff_failed', locale: DataCycleCore.ui_locales.first), flash[:alert]
    end
  end
end
