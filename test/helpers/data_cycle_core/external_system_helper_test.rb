# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ExternalSystemHelperTest < ActionView::TestCase
    include DataCycleCore::ExternalSystemHelper
    include DataCycleCore::AdministrationHelper
    include DataCycleCore::UiLocaleHelper

    test 'external_systems_tooltip is empty without a source or syncs' do
      assert_equal '', external_systems_tooltip(nil, nil)
    end

    test 'external_systems_tooltip marks the primary source and counts its sync once' do
      content = primary_and_duplicates_content('Tooltip')

      assert_equal "#{@system.name} * (2)<br>#{@other_system.name}", external_systems_tooltip(content.external_source, content.external_system_syncs)
    end

    test 'external_sync_status_icon picks an icon per sync type' do
      assert_includes external_sync_status_icon('success', 'import'), 'fa-stack'
      assert_includes external_sync_status_icon('success', 'duplicate'), 'fa-clone'
      assert_includes external_sync_status_icon('success', 'something'), 'fa-link'
    end

    test 'external_sync_status_icon overrides the icon for pending and failed states' do
      assert_includes external_sync_status_icon('pending', 'import'), 'fa-refresh'
      assert_includes external_sync_status_icon('failure', 'export'), 'fa-times'
      assert_includes external_sync_status_icon('error', 'import'), 'fa-times'
    end

    test 'external_sync_status_icon adds a tooltip when a status message is requested' do
      assert_includes external_sync_status_icon('success', 'import', include_status_message: true), 'data-dc-tooltip'
    end

    test 'external_sync_status_icon only includes the webhook error when explicitly shown' do
      exception_data = { 'status' => 500, 'message' => 'boom' }

      hidden = external_sync_status_icon('failure', 'export', exception_data:, include_status_message: true)
      shown = external_sync_status_icon('failure', 'export', exception_data:, include_status_message: true, show_webhook_error: true)

      assert_not_includes hidden, 'boom'
      assert_includes shown, 'boom'
    end

    test 'external_sync_status_icon ignores a non-hash exception_data' do
      result = external_sync_status_icon('failure', 'export', exception_data: 'a plain string', include_status_message: true, show_webhook_error: true)

      assert_not_includes result, 'plain string'
    end

    test 'last_step_status derives a status from the try timestamps' do
      assert_equal 'unkown', last_step_status({})
      assert_equal 'done', last_step_status({ 'last_try' => 'x', 'status' => 'done' })
      assert_equal 'finished', last_step_status({ 'last_try' => '2024-01-01', 'last_successful_try' => '2024-01-01' })
      assert_equal 'running', last_step_status({ 'last_try' => '2024-01-02', 'last_successful_try' => '2024-01-01' })
      assert_equal 'error', last_step_status({ 'last_try' => '2024-01-01', 'last_successful_try' => '2024-01-02' })
    end

    test 'last_step_icon picks a direction icon from the key prefix' do
      assert_includes last_step_icon('d_pull'), 'fa-long-arrow-down'
      assert_includes last_step_icon('i_push'), 'fa-long-arrow-right'
      assert_includes last_step_icon('other'), 'fa-circle'
      assert_includes last_step_icon(nil), 'fa-circle'
    end

    test 'last_step_duration renders a status icon when not finished' do
      assert_includes last_step_duration(nil, 'running'), 'fa-spinner'
      assert_includes last_step_duration('x', 'error'), 'fa-times'
      assert_includes last_step_duration(nil, 'other'), 'fa-circle'
    end

    test 'last_step_duration formats the duration with a scaled unit' do
      assert_includes last_step_duration(30, 'finished'), '30s'
      assert_includes last_step_duration(120, 'finished'), '2m'
      assert_includes last_step_duration(7200, 'finished'), '2h'
    end

    test 'last_step_tooltip is nil without a last try' do
      assert_nil last_step_tooltip({})
    end

    test 'last_step_tooltip renders the last try timestamp' do
      assert_includes last_step_tooltip({ 'last_try' => '2024-01-15T09:30:00' }), '15.01.2024 09:30'
    end

    test 'external_system_template_paths is indexed by file basename' do
      assert_kind_of Hash, external_system_template_paths
    end

    test 'external_systems_with_details includes the primary external source' do
      es = struct_double(name: 'Feratel', last_successful_import: Time.zone.now, id: 'es-1')
      es.define_singleton_method(:external_detail_url) { |_c| 'http://example.com/detail' }
      es.define_singleton_method(:external_url) { |_c| 'http://example.com/edit' }

      syncs_relation = Object.new
      def syncs_relation.includes(*_args) = self

      def syncs_relation.find_each
      end

      content = struct_double(
        external_source: es,
        external_system_syncs: syncs_relation,
        updated_at: Time.zone.now,
        external_key: 'key-1',
        id: 'c-1'
      )

      result = external_systems_with_details(content)

      assert result.key?(es)
      assert_equal ['success'], result[es]['meta']['status']
      assert_equal 'key-1', result[es]['import'].first[:external_key]
    end

    test 'external_systems_with_details lists the primary source once, without an id to switch onto' do
      content = primary_and_duplicates_content('Details')
      entries = external_systems_with_details(content).values.flat_map { |details| details.except('meta').values.flatten }

      assert_equal([[nil, true]], entries.select { |entry| entry[:external_key] == 'Details-primary' }.map { |entry| [entry[:id], entry[:primary]] })
      assert_equal 2, external_systems_with_details(content)[@system]['meta']['count']
    end

    test 'external_system_template_options lists templates not yet configured' do
      dir = Dir.mktmpdir
      path = File.join(dir, 'my_new_system.yml.erb')
      File.write(path, "name: my_new_system\nidentifier: my_new_system\n")

      DataCycleCore.stub(:external_system_template_paths, [path]) do
        assert_includes external_system_template_options, 'my_new_system'
      end
    ensure
      FileUtils.remove_entry(dir) if dir
    end

    test 'last_step_tooltip names the credentials behind a step, failures first and capped' do
      @active_ui_locale = :en
      entry = ->(status) { { 'last_try' => '2024-01-15T09:30:00', 'status' => status, 'credential_scoped' => true } }
      # Credential details are ordered worst first.
      credentials = {
        'Kufstein' => entry.call('error'),
        'Radstadt' => entry.call('running')
      }.merge(['Flachau', 'Filzmoos', 'Wagrain', 'Brixental', 'Oetztal'].index_with { entry.call('finished') })

      # The total includes credentials without a step entry.
      data = { 'last_try' => '2024-01-15T09:30:00', 'credentials' => credentials, 'credentials_total' => 149 }
      html = last_step_tooltip(data, 'error')

      assert_includes html, 'per credential (1 of 149 failed)'
      assert_includes html, 'Kufstein'
      assert_includes html, 'Filzmoos'
      assert_not_includes html, 'Brixental'
      assert_not_includes html, 'Oetztal'
      assert_includes html, 'and 2 more'
    end

    test 'last_step_tooltip says whether a credential timestamp is its own run or the full run' do
      @active_ui_locale = :en
      credentials = {
        'Kufstein' => { 'last_try' => '2024-01-15T09:30:00', 'status' => 'error', 'credential_scoped' => true },
        'Radstadt' => { 'last_try' => '2024-01-16T09:30:00', 'status' => 'finished', 'credential_scoped' => false }
      }

      html = last_step_tooltip({ 'last_try' => '2024-01-16T09:30:00', 'credentials' => credentials }, 'error')

      assert_includes html, 'Kufstein: 15.01.2024 09:30 (by_cred)'
      assert_includes html, 'Radstadt: 16.01.2024 09:30 (full run)'
    end

    test 'last_step_tooltip says which run the step timestamps themselves describe' do
      @active_ui_locale = :en
      credentials = { 'Kufstein' => { 'last_try' => '2024-01-15T09:30:00', 'status' => 'finished', 'credential_scoped' => true } }
      data = {
        'last_try' => '2024-01-10T09:30:00',
        'last_successful_try' => '2024-01-10T09:30:00',
        'credentials' => credentials
      }

      assert_includes last_step_tooltip(data.merge('full_run_timestamps' => true), 'finished'), 'last try (full run):'
      assert_includes last_step_tooltip(data.merge('full_run_timestamps' => false), 'finished'), 'last try (by_cred):'
      assert_includes last_step_tooltip(data.except('credentials'), 'finished'), 'last try:'
    end

    test 'last_step_tooltip leaves out the credential list for a step without credential entries' do
      @active_ui_locale = :en
      html = last_step_tooltip({ 'last_try' => '2024-01-15T09:30:00', 'credentials' => {} }, 'finished')

      assert_includes html, '15.01.2024'
      assert_not_includes html, 'credentials failed'
    end

    test 'last_step_tooltip renders the last successful try when it differs' do
      data = {
        'last_try' => '2024-01-15T09:30:00',
        'last_try_time' => 120,
        'last_successful_try' => '2024-01-14T09:30:00',
        'last_successful_try_time' => 60
      }

      html = last_step_tooltip(data, 'finished')

      assert_includes html, '14.01.2024'
    end

    private

    # a content imported from @system, with a duplicate sync of @system and one of @other_system
    def primary_and_duplicates_content(name)
      @system = DataCycleCore::ExternalSystem.find_by!(identifier: 'local-system')
      @other_system = DataCycleCore::ExternalSystem.find_by!(identifier: 'remote-system')
      content = DataCycleCore::TestPreparations.create_content(template_name: 'Artikel', data_hash: { name: "External System Helper #{name}" })
      content.update!(external_source_id: @system.id, external_key: "#{name}-primary")
      content.external_system_syncs.create!(external_system: @system, external_key: "#{name}-duplicate", sync_type: 'duplicate')
      content.external_system_syncs.create!(external_system: @other_system, external_key: "#{name}-other", sync_type: 'duplicate')
      content.reload
    end
  end
end
