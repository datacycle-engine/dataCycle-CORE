# frozen_string_literal: true

require 'test_helper'
require 'tmpdir'

module DataCycleCore
  # Focused coverage for the pure data-transformation helpers, the empty/error
  # load paths and the embedded validation contracts of ImportExternalSystems
  # that the fixture-driven spec does not reach. Named distinctly to avoid a
  # parallel_tests test-class collision with the existing spec.
  class ImportExternalSystemsCoverageTest < DataCycleCore::TestCases::ActiveSupportTestCase
    def subject = DataCycleCore::MasterData::ImportExternalSystems

    # --- pure transformation helpers --------------------------------------------------

    test 'add_export_defaults! recurses into hashes and transforms scalar leaves' do
      data = { 'h' => { 'strategy' => 'Foo' }, 's' => 'plain' }
      result = subject.add_export_defaults!(data, 'DataCycleCore::Export::Generic')

      assert_same data, result
      assert_equal 'plain', data['s'] # not a module-path property -> untouched
      assert_kind_of String, data['h']['strategy'] # module-path property -> namespaced
    end

    test 'add_export_defaults! returns early for blank data' do
      assert_nil subject.add_export_defaults!(nil, 'DataCycleCore::Export::Generic')
    end

    test 'sort_steps_by_position! keeps a step whose position has neither before nor after' do
      steps = { 's1' => { 'position' => { 'foo' => 'bar' } }, 's2' => { 'x' => 1 } }

      # an unresolvable position must leave the step in place, not drop it
      assert_equal ['s1', 's2'], subject.sort_steps_by_position!(steps).keys
    end

    test 'sort_steps_by_position! keeps a step whose after/before references a missing step' do
      after_missing = { 's1' => { 'position' => { 'after' => 'nope' } }, 's2' => { 'x' => 1 } }
      before_missing = { 's1' => { 'position' => { 'before' => 'nope' } }, 's2' => { 'x' => 1 } }

      assert_equal ['s1', 's2'], subject.sort_steps_by_position!(after_missing).keys
      assert_equal ['s1', 's2'], subject.sort_steps_by_position!(before_missing).keys
    end

    test 'sort_steps_by_position! reorders steps with a valid after/before anchor' do
      after_steps = { 'a' => { 'x' => 1 }, 'b' => { 'x' => 2 }, 'c' => { 'position' => { 'after' => 'a' } } }
      before_steps = { 'a' => { 'x' => 1 }, 'b' => { 'x' => 2 }, 'c' => { 'position' => { 'before' => 'a' } } }

      assert_equal ['a', 'c', 'b'], subject.sort_steps_by_position!(after_steps).keys
      assert_equal ['c', 'a', 'b'], subject.sort_steps_by_position!(before_steps).keys
    end

    test 'transform_module_paths maps over array values' do
      result = subject.transform_module_paths('endpoint', ['Foo', 'Bar'], 'DataCycleCore::Generic::Common', 'Import')

      assert_kind_of Array, result
      assert_equal 2, result.size
    end

    # --- load_all / validate_all / import_all -----------------------------------------

    test 'validate_all reports no external systems for an empty path' do
      assert_nil subject.validate_all(paths: Pathname.new('/nonexistent/dc-coverage'))
    end

    test 'load_all captures a YAML parse error per file' do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'broken.yml'), "name: [unterminated\n")
        errors = subject.load_all(paths: Pathname.new(dir), validation: false)

        assert(errors.any? { |e| e.include?('could not access the YML File') })
      end
    end

    test 'import_all nullifies credentials and imports systems found at a path' do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'cov.yml'), { 'name' => 'Cov Import System', 'identifier' => 'cov_import_system' }.to_yaml)
        subject.import_all(paths: Pathname.new(dir), validation: false)

        assert DataCycleCore::ExternalSystem.exists?(identifier: 'cov_import_system')
      end
    end

    test 'import_all clears the credentials of every system once all configs pass' do
      existing = DataCycleCore::ExternalSystem.create!(name: 'Cov Credentials System', identifier: 'cov_credentials_system', credentials: { 'token' => 'secret' })

      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'valid.yml'), { 'name' => 'Cov Valid System', 'identifier' => 'cov_valid_system' }.to_yaml)

        assert_empty subject.import_all(paths: Pathname.new(dir))
      end

      assert_nil existing.reload.credentials
    end

    test 'import_all saves nothing and keeps every credential while a config fails its contract' do
      existing = DataCycleCore::ExternalSystem.create!(name: 'Cov Credentials System', identifier: 'cov_credentials_system', credentials: { 'token' => 'secret' })

      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'valid.yml'), { 'name' => 'Cov Valid System', 'identifier' => 'cov_valid_system' }.to_yaml)
        File.write(File.join(dir, 'invalid.yml'), { 'identifier' => 'cov_invalid_system' }.to_yaml)

        assert_not_empty subject.import_all(paths: Pathname.new(dir))
      end

      assert_equal({ 'token' => 'secret' }, existing.reload.credentials)
      assert_not DataCycleCore::ExternalSystem.exists?(identifier: 'cov_valid_system')
    end

    test 'import_all in development clears every credential and saves nothing while a config fails its contract' do
      existing = DataCycleCore::ExternalSystem.create!(name: 'Cov Credentials System', identifier: 'cov_credentials_system', credentials: { 'token' => 'secret' })

      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'valid.yml'), { 'name' => 'Cov Valid System', 'identifier' => 'cov_valid_system' }.to_yaml)
        File.write(File.join(dir, 'invalid.yml'), { 'identifier' => 'cov_invalid_system' }.to_yaml)

        Rails.stub(:env, ActiveSupport::EnvironmentInquirer.new('development')) do
          assert_not_empty subject.import_all(paths: Pathname.new(dir))
        end
      end

      assert_nil existing.reload.credentials
      assert_not DataCycleCore::ExternalSystem.exists?(identifier: 'cov_valid_system')
    end

    # --- embedded validation contracts ------------------------------------------------

    test 'ExternalSystemHeaderContract validates the shape of config.transformations' do
      result = subject::ExternalSystemHeaderContract.new.call(
        {
          name: 'X', identifier: 'x',
          config: { transformations: { a: 'not-an-array', b: ['not-a-hash'], c: [{}] } }
        }
      )
      messages = result.errors.map(&:text)

      assert(messages.any? { |m| m.include?('must be an array of rule hashes') })
      assert(messages.any? { |m| m.include?('must be a hash') })
      assert(messages.any? { |m| m.include?('type must be a non-empty string') })
      assert(messages.any? { |m| m.include?('property must be a non-empty string') })
      assert(messages.any? { |m| m.include?('values must be an array') })
    end

    test 'ExternalSystemHeaderContract only accepts ISO 8601 error_notification durations' do
      errors_for = lambda do |error_notification|
        subject::ExternalSystemHeaderContract.new.call({ name: 'X', identifier: 'x', default_options: { error_notification: } }).errors.to_h.dig(:default_options, :error_notification)
      end

      assert_nil(errors_for.call({ grace_period: 'P2D', repeat_interval: 'P7D' }))
      assert_equal([:grace_period, :repeat_interval], errors_for.call({ grace_period: '2 days', repeat_interval: '7 days' })&.keys&.sort)

      per_type = { download: { error_notification: { grace_period: 'P2D', repeat_interval: '7 days' } } }
      errors = subject::ExternalSystemHeaderContract.new.call({ name: 'X', identifier: 'x', default_options: per_type }).errors.to_h

      assert_equal([:repeat_interval], errors.dig(:default_options, :download, :error_notification)&.keys)
    end

    test 'ExternalSystemHeaderContract requires a grace_period on every error_notification level' do
      errors_for = lambda do |default_options|
        subject::ExternalSystemHeaderContract.new.call({ name: 'X', identifier: 'x', default_options: }).errors.to_h[:default_options]
      end

      types = [:import, :download]
      [nil, ''].each do |grace_period|
        notification = { emails: ['ops@example.com'], grace_period: }.compact

        assert_equal([:grace_period], errors_for.call({ error_notification: notification })[:error_notification]&.keys)
        types.each do |type|
          assert_equal([:grace_period], errors_for.call({ type => { error_notification: notification } }).dig(type, :error_notification)&.keys)
        end
      end

      assert_nil(errors_for.call({ error_notification: { grace_period: 'P1D' } }))
      # error_notification itself stays optional: a system without notifications needs no grace_period
      assert_nil(errors_for.call({ locales: ['de'] }))
      assert_nil(subject::ExternalSystemHeaderContract.new.call({ name: 'X', identifier: 'x' }).errors.to_h[:default_options])
    end

    test 'ExternalSystemHeaderContract requires a repeat_interval on the download notification of a webhook system' do
      webhook = { api_strategy: 'DataCycleCore::Generic::Common::LoggingWebhook' }
      errors_for = lambda do |default_options, config = webhook|
        subject::ExternalSystemHeaderContract.new.call({ name: 'X', identifier: 'x', default_options:, config: }).errors.to_h[:default_options]
      end
      once = { grace_period: 'P1D' }
      repeating = { grace_period: 'P1D', repeat_interval: 'P1D' }

      assert_equal([:repeat_interval], errors_for.call({ error_notification: once })&.dig(:error_notification)&.keys)
      # a per-type block replaces the top-level one, so the download block is the one webhook failures use
      assert_equal([:repeat_interval], errors_for.call({ error_notification: repeating, download: { error_notification: once } })&.dig(:download, :error_notification)&.keys)

      assert_nil(errors_for.call({ error_notification: repeating, import: { error_notification: once } }))
      assert_nil(errors_for.call({ error_notification: repeating }))
      assert_nil(errors_for.call({ locales: ['de'] }))
      assert_nil(errors_for.call({ error_notification: once }, {}))
    end

    # dc:validate checks a system after the extends merge, so its api_strategy can come from the base.
    test 'validate_all requires a repeat_interval when a config adds error_notification to a webhook base' do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'base.yml'), { 'name' => 'Webhook Base', 'identifier' => 'webhook_base', 'abstract' => true, 'config' => { 'api_strategy' => 'DataCycleCore::Generic::Common::Webhook' } }.to_yaml)
        File.write(File.join(dir, 'project.yml'), { 'name' => 'Webhook Project', 'extends' => 'webhook_base', 'default_options' => { 'error_notification' => { 'grace_period' => 'P1D' } } }.to_yaml)

        assert_equal(['Webhook Project.default_options.error_notification.repeat_interval => is required for a system with an api_strategy (webhook), and also re-sends the mail of every failing download step'], subject.validate_all(paths: Pathname.new(dir)))
      end
    end

    test 'ExternalSystemHeaderContract takes default_options.page_timeout as positive seconds only' do
      contract = subject::ExternalSystemHeaderContract.new
      header = ->(page_timeout) { { name: 'X', identifier: 'x', default_options: { page_timeout: } } }

      assert_predicate contract.call(header.call(7200)), :success?
      assert_predicate contract.call(header.call('2h')), :failure?
      assert_predicate contract.call(header.call(0)), :failure?
    end

    test 'ExternalSystemStepContract flags a position referencing a missing step' do
      contract = subject::ExternalSystemStepContract.new
      contract.steps = { existing_step: {} }
      result = contract.call({ sorting: 1, position: { before: 'missing_step' } })

      assert(result.errors.map(&:text).any? { |m| m.include?('missing for position') })
    end
  end
end
