# frozen_string_literal: true

require 'test_helper'
require 'minitest/spec'
require 'minitest/autorun'
require 'helpers/minitest_spec_helper'

describe DataCycleCore::ExternalSystem do
  include DataCycleCore::MinitestSpecHelper
  include DataCycleCore::RepeatedFailureHelper

  subject do
    @subject ||= DataCycleCore::ExternalSystem.create(
      name: 'System Test',
      credentials: {
        host: 'https://test/',
        end_point: 'maps/api/place/',
        key: 'testkey'
      },
      config: {
        export_config: {},
        refresh_config: {},
        download_config: {
          places: {
            sorting: 1,
            source_type: 'places',
            endpoint: 'DataCycleCore::Generic::Places::Endpoint',
            download_strategy: 'DataCycleCore::Generic::Common::DownloadBulkMarkDeletedFromEndpoint'
          },
          places_detail: {
            sorting: 2,
            source_type: 'places_detail',
            read_type: 'places',
            endpoint: 'DataCycleCore::Generic::Places::Endpoint',
            download_strategy: 'DataCycleCore::Generic::Common::DownloadBulkMarkDeletedFromEndpoint'
          }
        },
        import_config: {
          keywords: {
            sorting: 1,
            source_type: 'places',
            import_strategy: 'DataCycleCore::Generic::Common::Cleanup',
            tree_label: 'Places - Tags',
            tag_id_path: 'types',
            tag_name_path: 'types',
            external_id_prefix: 'Places - Tags - '
          },
          places: {
            sorting: 2,
            source_type: 'places_detail',
            import_strategy: 'DataCycleCore::Generic::Common::Cleanup',
            transformations: {
              place: {
                content_type: 'DataCycleCore::Thing',
                template: 'Örtlichkeit'
              }
            }
          }
        }
      }
    )
  end

  it 'import step successful' do
    collect_arguments = lambda do |*_args|
      true
    end

    subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, collect_arguments do
      subject.import_step('places', {}, subject.download_config['places'])
    end

    assert_predicate(subject.last_try('places', :download), :present?)
    assert_predicate(subject.last_try_time('places', :download), :present?)
    assert_predicate(subject.last_successful_try('places', :download), :present?)
    assert_predicate(subject.last_successful_try_time('places', :download), :present?)
  end

  it 'import step fails' do
    collect_arguments = lambda do |*_args|
      false
    end

    subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, collect_arguments do
      subject.import_step('places', {}, subject.download_config['places'])
    end

    assert_predicate(subject.last_try('places', :download), :present?)
    assert_predicate(subject.last_try_time('places', :download), :present?)
    assert_nil(subject.last_successful_try('places', :download))
    assert_nil(subject.last_successful_try_time('places', :download))
  end

  it 'import step error' do
    collect_arguments = lambda do |*_args|
      # forced error to check behaviour of last_try entries if import has an exception
      raise 'forced error'
    end

    assert_raises RuntimeError do
      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, collect_arguments do
        subject.import_step('places', {}, subject.download_config['places'])
      end
    end

    assert_predicate(subject.last_try('places', :download), :present?)
    assert_predicate(subject.last_try_time('places', :download), :present?)
    assert_nil(subject.last_successful_try('places', :download))
    assert_nil(subject.last_successful_try_time('places', :download))
  end

  it 'import_one imports its record without touching the step timestamps' do
    subject.set_import_step_time_info('i_keywords', { 'last_try' => 3.days.ago, 'last_successful_try' => 3.days.ago, 'status' => 'finished' })
    subject.save!
    recorded = subject.reload.last_import_step_time_info.deep_dup
    received = nil

    subject.import_config.dig('keywords', 'import_strategy').constantize.stub :import_data, ->(**kwargs) { received = kwargs[:options] } do
      subject.import_one('keywords', 'place-1')
    end

    assert_equal('place-1', received.dig(:import, :source_filter, :external_id))
    assert_equal(recorded, subject.reload.last_import_step_time_info)
  end

  it 'download_one downloads its record without touching the step timestamps' do
    subject.set_import_step_time_info('d_places', { 'last_try' => 3.days.ago, 'last_successful_try' => 3.days.ago, 'status' => 'finished' })
    subject.save!
    recorded = subject.reload.last_import_step_time_info.deep_dup
    received = nil

    subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, ->(**kwargs) { received = kwargs[:options] } do
      subject.download_one('places', 'place-1')
    end

    assert_equal(['place-1'], received[:external_keys])
    assert_equal(recorded, subject.reload.last_import_step_time_info)
  end

  it 'import_one and download_one name an unknown stage' do
    import_error = assert_raises(RuntimeError) { subject.import_one('unknown', 'place-1') }
    download_error = assert_raises(RuntimeError) { subject.download_one('unknown', 'place-1') }

    assert_equal('unknown importer name: unknown', import_error.message)
    assert_equal('unknown downloader name: unknown', download_error.message)
  end

  it 'a run capped by max_count imports without touching the step timestamps' do
    subject.set_import_step_time_info('i_keywords', { 'last_try' => 3.days.ago, 'last_successful_try' => 3.days.ago, 'status' => 'finished' })
    subject.save!
    recorded = subject.reload.last_import_step_time_info.deep_dup
    caps = []

    subject.import_config.dig('keywords', 'import_strategy').constantize.stub :import_data, ->(**kwargs) { caps << kwargs.dig(:options, :max_count) } do
      subject.import({ max_count: 1 })
    end

    assert_equal([1, 1], caps)
    assert_equal(recorded, subject.reload.last_import_step_time_info)
  end

  it 'download successful' do
    collect_arguments = lambda do |*_args|
      true
    end

    subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, collect_arguments do
      subject.download
    end

    assert_predicate(subject.last_try('places', :download), :present?)
    assert_predicate(subject.last_try_time('places', :download), :present?)
    assert_predicate(subject.last_successful_try('places', :download), :present?)
    assert_predicate(subject.last_successful_try_time('places', :download), :present?)
  end

  it 'import successful' do
    collect_arguments = lambda do |*_args|
      true
    end

    subject.import_config.dig('keywords', 'import_strategy').constantize.stub :import_data, collect_arguments do
      subject.import
    end

    assert_predicate(subject.last_try('keywords', :import), :present?)
    assert_predicate(subject.last_try_time('keywords', :import), :present?)
    assert_predicate(subject.last_successful_try('keywords', :import), :present?)
    assert_predicate(subject.last_successful_try_time('keywords', :import), :present?)
  end

  it 'a step reporting a failure without raising keeps the run unsuccessful and still runs later steps' do
    called = []
    first_fails = lambda do |options:, **|
      called << options.dig(:import, :name)
      called.last != 'keywords'
    end

    result = subject.import_config.dig('keywords', 'import_strategy').constantize.stub :import_data, first_fails do
      subject.import
    end

    assert_equal(['keywords', 'places'], called)
    assert_not(result)
    assert_predicate(subject.last_import, :present?)
    assert_nil(subject.reload.last_successful_import)
    assert_predicate(subject.last_successful_try('places', :import), :present?)

    subject.import_config.dig('keywords', 'import_strategy').constantize.stub :import_data, ->(**) { true } do
      assert(subject.import)
    end

    assert_predicate(subject.reload.last_successful_import, :present?)
  end

  # The notification marker is written from inside a running step, so the step's own timestamp write
  # must not drop it again — and the success that write records is what re-arms the notification.
  it 'the repeated failure marker survives the step timestamp write and a success re-arms it' do
    subject.update!(default_options: { 'error_notification' => { 'grace_period' => 'PT0S', 'emails' => ['ops@datacycle.at'] } })
    subject.reload
    subject.set_import_step_time_info('i_keywords', { 'last_successful_try' => 3.days.ago, 'status' => 'finished' })
    subject.save!

    events = capture_repeated_failures { subject.check_for_repeated_failure('import', StandardError.new('boom'), 'keywords') }
    marker = subject.step_info_for('i_keywords')['error_notified_at']

    assert_not_nil(marker)
    assert_equal(1, events.size)

    subject.import_config.dig('keywords', 'import_strategy').constantize.stub :import_data, ->(*_args) { true } do
      subject.import_step('keywords', {}, subject.import_config['keywords'])
    end

    assert_equal(marker, DataCycleCore::ExternalSystem.find(subject.id).step_info_for('i_keywords')['error_notified_at'])

    events = capture_repeated_failures { subject.check_for_repeated_failure('import', StandardError.new('boom'), 'keywords') }

    assert_equal(1, events.size)
  end

  describe 'with multiple credentials configured' do
    subject do
      @multi_credential_subject ||= DataCycleCore::ExternalSystem.create(
        name: 'System Test Multi Credentials',
        credentials: [
          { credential_key: 'a', host: 'https://a.test/', key: 'keya' },
          { credential_key: 'b', host: 'https://b.test/', key: 'keyb' }
        ],
        config: {
          download_config: {
            places: {
              sorting: 1,
              source_type: 'places',
              endpoint: 'DataCycleCore::Generic::Places::Endpoint',
              download_strategy: 'DataCycleCore::Generic::Common::DownloadBulkMarkDeletedFromEndpoint'
            }
          },
          import_config: {
            keywords: {
              sorting: 1,
              source_type: 'places',
              import_strategy: 'DataCycleCore::Generic::Common::Cleanup',
              tree_label: 'Places - Tags',
              tag_id_path: 'types',
              tag_name_path: 'types',
              external_id_prefix: 'Places - Tags - '
            }
          }
        }
      )
    end

    it 'retains a scoped notification marker when the failing step writes its final timestamps' do
      subject.update!(default_options: { 'error_notification' => { 'grace_period' => 'P2D', 'emails' => ['ops@test'] } })
      subject.reload
      subject.set_import_step_time_info('d_places', {
        last_try: 3.days.ago.iso8601,
        failing_since: 3.days.ago.iso8601,
        status: 'error'
      }, credential_key: 'a')
      subject.save!
      failing_download = lambda do |*_args|
        subject.check_for_repeated_failure(:download, nil, 'places', 'a')
        raise 'download failed'
      end

      events = capture_repeated_failures('download') do
        subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, failing_download do
          assert_raises(RuntimeError) { subject.import_step('places', { credential_key: 'a' }, subject.download_config['places']) }
        end
        marker = subject.last_import_step_time_info.dig('d_places', 'credentials', 'a', 'error_notified_at')

        assert_predicate(marker, :present?)
        assert_equal(marker, subject.reload.last_import_step_time_info.dig('d_places', 'credentials', 'a', 'error_notified_at'))
        subject.check_for_repeated_failure(:download, nil, 'places', 'a')
      end

      assert_equal(1, events.size)
    end

    it 'records a run scoped to a single credential_key under its own entry, leaving the shared entry untouched' do
      collect_arguments = lambda do |*_args|
        true
      end

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, collect_arguments do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      assert_nil(subject.last_try('places', :download))
      assert_nil(subject.last_successful_try('places', :download))
      assert_predicate(subject.last_try('places', :download, credential_key: 'a'), :present?)
      assert_predicate(subject.last_try_time('places', :download, credential_key: 'a'), :present?)
      assert_predicate(subject.last_successful_try('places', :download, credential_key: 'a'), :present?)
      assert_predicate(subject.last_successful_try_time('places', :download, credential_key: 'a'), :present?)
    end

    it 'does not record a failed credential-scoped run as successful' do
      collect_arguments = lambda do |*_args|
        false
      end

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, collect_arguments do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      assert_predicate(subject.last_try('places', :download, credential_key: 'a'), :present?)
      assert_nil(subject.last_successful_try('places', :download, credential_key: 'a'))
    end

    it 'tracks failing_since across a failure episode: sets it once, clears it on success, resets it on the next episode' do
      failure = ->(*_args) { false }
      success = ->(*_args) { true }
      strategy = subject.download_config.dig('places', 'download_strategy').constantize

      strategy.stub :download_content, failure do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end
      first_failing_since = subject.failing_since('places', :download, credential_key: 'a')

      assert_predicate(first_failing_since, :present?)

      strategy.stub :download_content, failure do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end
      # A second, consecutive failure must not push failing_since forward.
      assert_equal(first_failing_since, subject.failing_since('places', :download, credential_key: 'a'))

      strategy.stub :download_content, success do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      assert_nil(subject.failing_since('places', :download, credential_key: 'a'))

      strategy.stub :download_content, failure do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end
      # A new failure episode after a success gets its own, later failing_since.
      assert_operator(subject.failing_since('places', :download, credential_key: 'a'), :>, first_failing_since)
    end

    it 'updates the shared step timestamp for a run covering all credentials' do
      collect_arguments = lambda do |*_args|
        true
      end

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, collect_arguments do
        subject.import_step('places', {}, subject.download_config['places'])
      end

      assert_predicate(subject.last_try('places', :download), :present?)
      assert_predicate(subject.last_try_time('places', :download), :present?)
      assert_predicate(subject.last_successful_try('places', :download), :present?)
      assert_predicate(subject.last_successful_try_time('places', :download), :present?)
    end

    it 'does not let a skip_save credential-scoped download touch the overall summary, even though a step write saves the record' do
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.download({})
      end
      subject.reload

      baseline_download = subject.last_download
      baseline_download_time = subject.last_download_time
      baseline_successful_download = subject.last_successful_download
      baseline_successful_download_time = subject.last_successful_download_time

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.download({ credential_key: 'a', skip_save: true })
      end
      subject.reload

      # The overall summary must still be exactly the full run's, untouched by the scoped run.
      assert_equal(baseline_download, subject.last_download)
      assert_equal(baseline_download_time, subject.last_download_time)
      assert_equal(baseline_successful_download, subject.last_successful_download)
      assert_equal(baseline_successful_download_time, subject.last_successful_download_time)

      # skip_save only suppresses the overall summary - the credential's own step tracking still works.
      assert_predicate(subject.last_try('places', :download, credential_key: 'a'), :present?)
      assert_predicate(subject.last_successful_try('places', :download, credential_key: 'a'), :present?)
    end

    it 'raises for an :import step scoped to an unknown credential_key instead of silently untracking it' do
      collect_arguments = lambda do |*_args|
        true
      end

      assert_raises RuntimeError do
        subject.import_config.dig('keywords', 'import_strategy').constantize.stub :import_data, collect_arguments do
          subject.import_step('keywords', { credential_key: 'unknown' }, subject.import_config['keywords'])
        end
      end
    end

    it 'source_steps_successful? does not require credentials that never ran a given step to succeed' do
      # e.g. a step scheduled for only some of a system's credentials - see #effective_step_entries.
      collect_arguments = lambda do |*_args|
        true
      end

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, collect_arguments do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      assert subject.source_steps_successful?('places', :download)
    end

    it 'source_steps_successful? requires every credential a step has actually run for to have succeeded' do
      success = ->(*_args) { true }
      failure = ->(*_args) { false }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, failure do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end
      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'b' }, subject.download_config['places'])
      end

      assert_not subject.source_steps_successful?('places', :download)

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      assert subject.source_steps_successful?('places', :download)
    end

    it "source_steps_successful? scoped to a credential_key ignores another credential's failure" do
      failure = ->(*_args) { false }
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, failure do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end
      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'b' }, subject.download_config['places'])
      end

      assert_not subject.source_steps_successful?('places', :download)
      assert subject.source_steps_successful?('places', :download, credential_key: 'b')
      assert_not subject.source_steps_successful?('places', :download, credential_key: 'a')
    end

    it 'step_info_for reflects a credential-scoped run that is still active after an earlier full run finished' do
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', {}, subject.download_config['places'])
      end

      json_key = subject.timestamp_key_for_step('places', :download)
      later = subject.last_try('places', :download) + 1.minute
      subject.set_import_step_time_info(json_key, { last_try: later, status: 'running' }, credential_key: 'a')

      assert_equal('running', subject.step_info_for(json_key)['status'])
    end

    it 'lets a later all-credentials run supersede an older credential-scoped entry' do
      failure = ->(*_args) { false }
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, failure do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      assert_nil(subject.last_successful_try('places', :download, credential_key: 'a'))

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', {}, subject.download_config['places'])
      end

      assert_predicate(subject.last_successful_try('places', :download, credential_key: 'a'), :present?)
    end

    it 'aggregates status across credentials, not just the freshest raw entry, so an older unresolved failure is not hidden by a later success' do
      failure = ->(*_args) { false }
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, failure do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end
      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'b' }, subject.download_config['places'])
      end

      json_key = subject.timestamp_key_for_step('places', :download)

      assert_equal('error', subject.step_info_for(json_key)['status'])
    end

    it 'resolves a stale credential-scoped failure against a later full success before aggregating last_successful_try' do
      failure = ->(*_args) { false }
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, failure do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end
      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', {}, subject.download_config['places'])
      end

      json_key = subject.timestamp_key_for_step('places', :download)
      info = subject.step_info_for(json_key)

      assert_equal('finished', info['status'])
      assert_predicate(info['last_successful_try'], :present?)
    end

    it 'keeps a failed full run standing for the credentials that have not re-run it since' do
      failure = ->(*_args) { false }
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, failure do
        subject.import_step('places', {}, subject.download_config['places'])
      end
      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      json_key = subject.timestamp_key_for_step('places', :download)

      # A scoped success must not hide another credential's failed full run.
      assert_not subject.source_steps_successful?('places', :download)
      assert_equal('error', subject.step_info_for(json_key)['status'])
      assert subject.source_steps_successful?('places', :download, credential_key: 'a')
      assert_not subject.source_steps_successful?('places', :download, credential_key: 'b')
    end

    it 'drops a failed full run once every configured credential has re-run the step since' do
      failure = ->(*_args) { false }
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, failure do
        subject.import_step('places', {}, subject.download_config['places'])
      end
      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
        subject.import_step('places', { credential_key: 'b' }, subject.download_config['places'])
      end

      json_key = subject.timestamp_key_for_step('places', :download)

      assert subject.source_steps_successful?('places', :download)
      assert_equal('finished', subject.step_info_for(json_key)['status'])
    end

    it 'stops showing the shared entry\'s date once every configured credential has superseded it' do
      subject.update(last_import_step_time_info: {
        'd_places' => {
          'last_try' => 10.days.ago.iso8601,
          'last_successful_try' => 10.days.ago.iso8601,
          'last_try_time' => 60.0,
          'last_successful_try_time' => 60.0,
          'status' => 'finished',
          'credentials' => {
            'a' => { 'last_try' => 2.hours.ago.iso8601, 'last_successful_try' => 2.hours.ago.iso8601, 'status' => 'finished' },
            'b' => { 'last_try' => 1.hour.ago.iso8601, 'status' => 'error' }
          }
        }
      })
      subject.reload

      info = subject.step_info_for('d_places')

      # The date must follow the credentials, not the full run they have all since superseded.
      assert_equal(subject.last_import_step_time_info.dig('d_places', 'credentials', 'b', 'last_try'), info['last_try'])
      assert_nil(info['last_successful_try'])
      assert_equal('error', info['status'])
      assert_not(info['full_run_timestamps'])
    end

    it 'lists a step\'s credentials worst state first, leaving out the ones no longer configured' do
      failure = ->(*_args) { false }
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end
      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, failure do
        subject.import_step('places', { credential_key: 'b' }, subject.download_config['places'])
      end

      json_key = subject.timestamp_key_for_step('places', :download)

      assert_equal(['b', 'a'], subject.credential_step_infos(json_key).keys)
      assert_equal('error', subject.credential_step_infos(json_key)['b']['status'])
      assert(subject.credential_step_infos(json_key).values.all? { |entry| entry['credential_scoped'] })

      # The newer full run supersedes b's scoped entry.
      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', {}, subject.download_config['places'])
      end

      assert_not(subject.credential_step_infos(json_key)['b']['credential_scoped'])

      row = subject.sorted_step_times.find { |step| step['key'] == json_key }

      assert_equal(2, row['credentials_total'])

      subject.update(credentials: [{ credential_key: 'a', host: 'https://a.test/', key: 'keya' }])
      subject.reload

      assert_equal(['a'], subject.credential_step_infos(json_key).keys)
    end

    it 'lists failed credentials represented only by the full run before successful scoped retries' do
      failure = ->(*_args) { false }
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, failure do
        subject.import_step('places', {}, subject.download_config['places'])
      end
      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      row = subject.sorted_step_times.find { |step| step['key'] == 'd_places' }
      entries = row['credentials']

      assert_equal('error', row['status'])
      assert_equal(2, row['credentials_total'])
      assert_equal(['b', 'a'], entries.keys)
      assert_equal(1, entries.count { |_key, entry| entry['status'] == 'error' })
      assert_equal('error', entries['b']['status'])
      assert_not(entries['b']['credential_scoped'])
      assert_equal(subject.last_try('places', :download), entries['b']['last_try'].in_time_zone)
      assert_equal('finished', entries['a']['status'])
      assert(entries['a']['credential_scoped'])
    end

    it 'lists only recorded credentials when there is no full run' do
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      assert_equal(['a'], subject.credential_step_infos('d_places').keys)
    end

    it 'stops counting the entry of a credential that is no longer configured' do
      failure = ->(*_args) { false }
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, failure do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end
      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'b' }, subject.download_config['places'])
      end

      json_key = subject.timestamp_key_for_step('places', :download)

      assert_not subject.source_steps_successful?('places', :download)

      subject.update(credentials: [{ credential_key: 'b', host: 'https://b.test/', key: 'keyb' }])
      subject.reload

      assert subject.source_steps_successful?('places', :download)
      assert_equal('finished', subject.step_info_for(json_key)['status'])
    end

    it 'fails closed once the only credential that ran a step is no longer configured' do
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      subject.update(credentials: [{ credential_key: 'b', host: 'https://b.test/', key: 'keyb' }])
      subject.reload

      # No history remains for a configured credential, so the guard fails closed.
      assert_not subject.source_steps_successful?('places', :download)
    end

    it 'falls back to the last full run for the cutoff of a credential that never succeeded on its own' do
      strategy = subject.download_config.dig('places', 'download_strategy').constantize

      strategy.stub :download_content, ->(*_args) { true } do
        subject.import_step('places', {}, subject.download_config['places'])
      end

      full_run = subject.last_successful_try('places', :download)

      strategy.stub :download_content, ->(*_args) { false } do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      # A failed scoped run must not hide the last successful full-run cutoff.
      assert_equal(full_run, subject.last_successful_try('places', :download, credential_key: 'a'))
      assert_predicate(subject.last_successful_try_time('places', :download, credential_key: 'a'), :present?)
    end

    it 'prefers a credential\'s own later success over the full run it supersedes' do
      strategy = subject.download_config.dig('places', 'download_strategy').constantize
      success = ->(*_args) { true }

      strategy.stub :download_content, success do
        subject.import_step('places', {}, subject.download_config['places'])
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      assert_operator(
        subject.last_successful_try('places', :download, credential_key: 'a'), :>,
        subject.last_successful_try('places', :download)
      )
    end

    it 'says nothing per credential about a step that has only ever had full runs' do
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', {}, subject.download_config['places'])
      end

      json_key = subject.timestamp_key_for_step('places', :download)

      # A shared-only step has no useful per-credential detail.
      assert_empty(subject.credential_step_infos(json_key))
      assert_empty(subject.sorted_step_times.find { |row| row['key'] == json_key }['credentials'])

      # The flag independently identifies the shared run.
      assert(subject.step_info_for(json_key)['full_run_timestamps'])
    end

    it 'reports a step with only full runs without handing out its stored entry' do
      subject.update(last_import_step_time_info: { 'd_places' => { 'last_try' => '2026-06-01T00:00:00+02:00', 'status' => 'finished' } })

      subject.step_info_for('d_places')['injected'] = true

      # Readers must not receive the stored hash by reference.
      assert_not(subject.last_import_step_time_info['d_places'].key?('injected'))
    end

    it 'pairs an aggregated timestamp with the duration of the run it names' do
      # With no shared entry, the row aggregates scoped runs.
      subject.update(last_import_step_time_info: {
        'd_places' => {
          'credentials' => {
            'a' => { 'last_try' => '2026-01-01T00:00:00+01:00', 'last_try_time' => 900.0, 'last_successful_try' => '2026-01-01T00:00:00+01:00', 'last_successful_try_time' => 900.0, 'status' => 'finished' },
            'b' => { 'last_try' => '2026-06-01T00:00:00+02:00', 'last_try_time' => 3.0, 'last_successful_try' => '2026-06-01T00:00:00+02:00', 'last_successful_try_time' => 3.0, 'status' => 'finished' }
          }
        }
      })
      subject.reload

      info = subject.step_info_for('d_places')

      # The duration belongs to the selected timestamp.
      assert_equal('2026-06-01T00:00:00+02:00', info['last_try'])
      assert_in_delta(3.0, info['last_try_time'])
      # The oldest success is the credential-wide cutoff.
      assert_equal('2026-01-01T00:00:00+01:00', info['last_successful_try'])
      assert_in_delta(900.0, info['last_successful_try_time'])
    end

    it 'reads a credential entry with no status as unknown, in the fold and in the order alike' do
      subject.update(last_import_step_time_info: {
        'd_places' => {
          'credentials' => {
            'a' => { 'last_try' => '2026-01-01T00:00:00+01:00', 'last_successful_try' => '2026-01-01T00:00:00+01:00', 'status' => 'finished' },
            'b' => { 'last_try' => '2026-01-02T00:00:00+01:00' }
          }
        }
      })
      subject.reload

      # Unknown prevents a successful aggregate and sorts ahead of finished.
      assert_equal('unknown', subject.step_info_for('d_places')['status'])
      assert_equal(['b', 'a'], subject.credential_step_infos('d_places').keys)
    end

    it 'still reports a repeated failure when a never-succeeded credential has been failing past its own grace period' do
      subject.update(
        default_options: { 'error_notification' => { 'grace_period' => 'PT1S', 'emails' => ['ops@test'] } },
        last_import_step_time_info: {
          'd_places' => {
            'last_try' => 10.days.ago.iso8601,
            'last_successful_try' => 10.days.ago.iso8601,
            'status' => 'finished',
            'credentials' => { 'b' => { 'last_try' => 1.hour.ago.iso8601, 'status' => 'error', 'failing_since' => 2.days.ago.iso8601 } }
          }
        }
      )
      subject.reload

      # b's own entry has no success of its own; failing_since is what escalates it.
      assert_nil subject.current_step_entry('places', :download, credential_key: 'b')['last_successful_try']

      events = capture_repeated_failures('download') { subject.check_for_repeated_failure(:download, nil, 'places', 'b') }

      assert_equal(1, events.size)
    end

    it 'does not escalate a credential failing for the first time, inside its own grace period' do
      subject.update(
        default_options: { 'error_notification' => { 'grace_period' => 'PT24H', 'emails' => ['ops@test'] } },
        last_import_step_time_info: {
          'd_places' => {
            'last_try' => 10.days.ago.iso8601,
            'last_successful_try' => 10.days.ago.iso8601,
            'status' => 'finished',
            'credentials' => { 'b' => { 'last_try' => 1.hour.ago.iso8601, 'status' => 'error', 'failing_since' => 1.hour.ago.iso8601 } }
          }
        }
      )
      subject.reload

      events = capture_repeated_failures('download') { subject.check_for_repeated_failure(:download, nil, 'places', 'b') }

      # b has only been failing for an hour; the shared entry's 10-day-old success must not shorten its grace period.
      assert_empty events
    end

    it 'does not escalate a credential that recently succeeded on its own, regardless of another credential\'s staleness' do
      subject.update(
        default_options: { 'error_notification' => { 'grace_period' => 'PT24H', 'emails' => ['ops@test'] } },
        last_import_step_time_info: {
          'd_places' => {
            'last_try' => 10.days.ago.iso8601,
            'last_successful_try' => 10.days.ago.iso8601,
            'status' => 'finished',
            'credentials' => { 'b' => { 'last_try' => 1.hour.ago.iso8601, 'last_successful_try' => 2.hours.ago.iso8601, 'status' => 'error', 'failing_since' => 1.hour.ago.iso8601 } }
          }
        }
      )
      subject.reload

      events = capture_repeated_failures('download') { subject.check_for_repeated_failure(:download, nil, 'places', 'b') }

      # b succeeded 2 hours ago on its own; the shared entry being 10 days stale must not contaminate its check.
      assert_empty events
    end

    it 'fails every entry a step left running in a single write' do
      subject.update(last_import_step_time_info: {
        'd_places' => {
          'last_try' => 1.hour.ago.iso8601,
          'status' => 'running',
          'credentials' => {
            'a' => { 'last_try' => 1.hour.ago.iso8601, 'status' => 'running' },
            'b' => { 'last_try' => 1.hour.ago.iso8601, 'status' => 'running' }
          }
        }
      })
      subject.reload

      updates = 0
      count_updates = ->(*, payload) { updates += 1 if payload[:sql]&.start_with?('UPDATE') }

      ActiveSupport::Notifications.subscribed(count_updates, 'sql.active_record') do
        subject.fail_running_steps!
      end

      info = subject.last_import_step_time_info['d_places']

      # Persist and broadcast the collected changes once.
      assert_equal(1, updates)
      assert_equal('error', info['status'])
      assert_equal(['error', 'error'], info['credentials'].values.pluck('status'))
    end

    it 'broadcasts only the step that changed, once that step has a row to replace' do
      success = ->(*_args) { true }
      broadcasts = []
      record = ->(_channel, **kwargs) { broadcasts << kwargs.slice(:target, :partial) }

      DataCycleCore::TurboService.stub(:broadcast_localized_update_to, record) do
        DataCycleCore::TurboService.stub(:broadcast_localized_replace_to, record) do
          subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
            2.times { subject.import_step('places', {}, subject.download_config['places']) }
          end
        end
      end

      table = { target: "import-steps-#{subject.id}", partial: 'data_cycle_core/dash_board/import_steps' }
      row = { target: "step-timestamp-#{subject.id}-d_places", partial: 'data_cycle_core/dash_board/import_step' }

      # The first update creates the missing row; later updates replace it.
      assert_equal([table, row, row, row], broadcasts)
    end
  end

  describe 'with a step only some of its multiple credentials are scheduled for' do
    subject do
      @feratel_style_subject ||= DataCycleCore::ExternalSystem.create(
        name: 'System Test Feratel Style',
        credentials: [
          { credential_key: 'a', host: 'https://a.test/', key: 'keya' },
          { credential_key: 'b', host: 'https://b.test/', key: 'keyb' }
        ],
        config: {
          download_config: {
            # This step is scheduled for only one credential.
            places: {
              sorting: 1,
              source_type: 'places',
              endpoint: 'DataCycleCore::Generic::Places::Endpoint',
              download_strategy: 'DataCycleCore::Generic::Common::DownloadBulkMarkDeletedFromEndpoint'
            },
            places_other: {
              sorting: 2,
              source_type: 'places',
              endpoint: 'DataCycleCore::Generic::Places::Endpoint',
              download_strategy: 'DataCycleCore::Generic::Common::DownloadBulkMarkDeletedFromEndpoint'
            }
          }
        }
      )
    end

    it "does not block a credential's success on a step that credential never runs" do
      success = ->(*_args) { true }

      # Each credential reports only the step it runs.
      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end
      subject.download_config.dig('places_other', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places_other', { credential_key: 'b' }, subject.download_config['places_other'])
      end

      assert subject.source_steps_successful?('places', :download, credential_key: 'a', step_names: 'places')
      assert subject.source_steps_successful?('places', :download, credential_key: 'b', step_names: 'places_other')
    end

    it 'reports the credential runs for a step that has never had a full run' do
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      info = subject.step_info_for(subject.timestamp_key_for_step('places', :download))

      # With no full run, the scoped runs provide the aggregate.
      assert_not(info['full_run_timestamps'])
      assert_predicate(info['last_successful_try'], :present?)
      assert_equal('finished', info['status'])
    end

    it 'blocks a credential-scoped run that has no download history at all, even with step_names given' do
      # Missing history fails closed.
      assert_not subject.source_steps_successful?('places', :download, credential_key: 'a')
      assert_not subject.source_steps_successful?('places', :download, credential_key: 'a', step_names: 'places')
    end

    it 'ignores a step_names filter that matches none of the steps feeding the source_type' do
      success = ->(*_args) { true }

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, success do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      # An unrelated filter must not pass vacuously.
      assert_not subject.source_steps_successful?('places', :download, credential_key: 'a', step_names: 'unrelated_step')
    end
  end

  describe 'with a single credential configured' do
    subject do
      @single_credential_subject ||= DataCycleCore::ExternalSystem.create(
        name: 'System Test Single Credential',
        credentials: [
          { credential_key: 'a', host: 'https://a.test/', key: 'keya' }
        ],
        config: {
          download_config: {
            places: {
              sorting: 1,
              source_type: 'places',
              endpoint: 'DataCycleCore::Generic::Places::Endpoint',
              download_strategy: 'DataCycleCore::Generic::Common::DownloadBulkMarkDeletedFromEndpoint'
            }
          }
        }
      )
    end

    it 'updates the step timestamp even when a credential_key is given' do
      collect_arguments = lambda do |*_args|
        true
      end

      subject.download_config.dig('places', 'download_strategy').constantize.stub :download_content, collect_arguments do
        subject.import_step('places', { credential_key: 'a' }, subject.download_config['places'])
      end

      assert_predicate(subject.last_try('places', :download), :present?)
      assert_predicate(subject.last_try_time('places', :download), :present?)
      assert_predicate(subject.last_successful_try('places', :download), :present?)
      assert_predicate(subject.last_successful_try_time('places', :download), :present?)
    end
  end
end
