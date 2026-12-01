# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class DcImportFunctionsRecordingLogger
    attr_reader :calls

    def initialize
      @calls = []
    end

    def method_missing(name, *args)
      @calls << [name, *args]
    end

    def respond_to_missing?(_name, _include_private = false)
      true
    end
  end

  DcImportFunctionsDummyUtilityObject = Struct.new(:logger) do
    def init_logging(_type)
      logger
    end

    def step_label(_options)
      'dummy step'
    end
  end

  class GenericCommonImportFunctionsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    SUBJECT = DataCycleCore::Generic::Common::ImportFunctions

    before(:all) do
      @external_source = DataCycleCore::ExternalSystem.create!(
        name: 'Import Functions Test System',
        identifier: 'import-functions-test-system',
        config: {
          'import_config' => {
            'functions test' => {
              'source_type' => 'ift_things',
              'import_strategy' => 'DataCycleCore::Generic::Common::ImportContents'
            }
          }
        }
      )
    end

    after(:all) do
      DataCycleCore::MongoHelper.drop_mongo_db('import-functions-test-system')
    end

    def utility_object(source_type, locales: [:de], mode: nil)
      DataCycleCore::Generic::ImportObject.new(
        external_source: @external_source,
        locales:,
        mode:,
        import: {
          source_type:,
          name: 'functions test',
          import_strategy: 'DataCycleCore::Generic::Common::ImportContents'
        }
      )
    end

    def seed_item(object, external_id, dump)
      object.with_mongodb do
        object.source_object.with(object.source_type) do |mongo_item|
          item = mongo_item.find_or_initialize_by(external_id:)
          item.dump = dump
          item.save!
        end
      end
    end

    # Mongoid maintains updated_at through its own callbacks, so a seeded item cannot be saved with a
    # past one -- update_all is a driver statement and writes the timestamp the delta filter reads.
    def age_item(object, external_id, timestamp)
      object.with_mongodb do
        object.source_object.with(object.source_type) do |mongo_item|
          mongo_item.where(external_id:).update_all(updated_at: timestamp)
        end
      end
    end

    def collecting_processor(processed)
      lambda do |utility_object:, raw_data:, locale:, options:| # rubocop:disable Lint/UnusedBlockArgument
        processed << { raw_data:, locale: }
      end
    end

    # Processor that reads `external_id` — a top-level document field, so any `dump.<locale>.<path>`
    # projection drops it and the read raises. Records the batch size it was handed so a test can tell
    # "the projection produced no document" apart from "the document was there and the read failed".
    def external_id_reading_processor(batch_sizes)
      lambda { |raw_data:, **|
        batch_sizes << raw_data.size
        raw_data.map(&:external_id)
      }
    end

    def legacy_iterator
      ->(mongo_item, _locale, source_filter) { mongo_item.where(source_filter) }
    end

    # The shape both delete strategies use. It matters for the delta bound: legacy_iterator is handed
    # `legacy_source_filter`, whose reverse_merge keeps only the first `$or` and so drops
    # with_deleted_since next to with_deleted -- FilterObject#query chains a `where` per filter instead.
    def filter_object_iterator
      ->(filter_object:) { filter_object.query }
    end

    test 'import_contents dispatches to import_sequential without iteration_strategy' do
      called = []
      collector = ->(**kwargs) { called << kwargs }

      SUBJECT.stub(:import_sequential, collector) do
        SUBJECT.import_contents(utility_object: :uo, iterator: :it, data_processor: :dp, options: {})
      end

      assert_equal [{ utility_object: :uo, iterator: :it, data_processor: :dp, options: {} }], called
    end

    test 'import_contents dispatches to the configured iteration_strategy' do
      called = []
      collector = ->(**kwargs) { called << kwargs }
      options = { iteration_strategy: 'import_all' }

      SUBJECT.stub(:import_all, collector) do
        SUBJECT.import_contents(utility_object: :uo, iterator: :it, data_processor: :dp, options:)
      end

      assert_equal [{ utility_object: :uo, iterator: :it, data_processor: :dp, options: }], called
    end

    test 'import_sequential processes all mongo items per locale' do
      object = utility_object('ift_sequential')
      seed_item(object, 'seq-1', { 'de' => { 'id' => 'seq-1', 'name' => 'eins' } })
      seed_item(object, 'seq-2', { 'de' => { 'id' => 'seq-2', 'name' => 'zwei' } })
      processed = []

      SUBJECT.import_sequential(
        utility_object: object,
        iterator: legacy_iterator,
        data_processor: collecting_processor(processed),
        options: { import: { name: 'sequential' } }
      )

      assert_equal 2, processed.size
      assert_equal [:de], processed.pluck(:locale).uniq
      assert_equal ['eins', 'zwei'], processed.map { |p| p[:raw_data]['name'] }.sort
    end

    test 'import_sequential skips deleted items and respects max_count' do
      object = utility_object('ift_sequential_max')
      seed_item(object, 'max-1', { 'de' => { 'id' => 'max-1', 'name' => 'eins' } })
      seed_item(object, 'max-2', { 'de' => { 'id' => 'max-2', 'name' => 'zwei', 'deleted_at' => Time.zone.now } })
      seed_item(object, 'max-3', { 'de' => { 'id' => 'max-3', 'name' => 'drei' } })
      processed = []

      SUBJECT.import_sequential(
        utility_object: object,
        iterator: legacy_iterator,
        data_processor: collecting_processor(processed),
        options: { import: { name: 'sequential' }, max_count: 1 }
      )

      assert_equal 1, processed.size
      assert_not_equal 'zwei', processed.first[:raw_data]['name']
    end

    # Seeds one item the last download left untouched (fd-old) and one it rewrote (fd-new), imports
    # both in +mode+ and returns the names the processor was handed.
    def import_names_by_mode(mode, source_type)
      object = utility_object(source_type, mode:)
      seed_item(object, 'fd-old', { 'de' => { 'id' => 'fd-old', 'name' => 'unveraendert' } })
      seed_item(object, 'fd-new', { 'de' => { 'id' => 'fd-new', 'name' => 'neu' } })
      age_item(object, 'fd-old', 10.days.ago)
      processed = []

      object.stub(:last_successful_try, 5.days.ago) do
        SUBJECT.import_sequential(
          utility_object: object,
          iterator: legacy_iterator,
          data_processor: collecting_processor(processed),
          options: { import: { name: source_type } }
        )
      end

      processed.map { |p| p[:raw_data]['name'] }.sort
    end

    # [#51777] full_delta is why ImportObject resolves the mode against its own list: the download
    # runs like full, while the import stays as narrow as an incremental one.
    test 'import_sequential in full_delta mode processes only items updated since the last successful try' do
      assert_equal ['neu'], import_names_by_mode(:full_delta, 'ift_full_delta')
    end

    test 'import_sequential in full mode processes items the download left untouched' do
      assert_equal ['neu', 'unveraendert'], import_names_by_mode(:full, 'ift_full_mode')
    end

    # Seeds one item flagged deleted before the last successful try (fd-del-old) and one flagged since
    # (fd-del-new), runs the delete step in +mode+ and returns the external ids it was handed.
    def deleted_ids_by_mode(mode, source_type)
      object = utility_object(source_type, mode:)
      seed_item(object, 'fd-del-old', { 'de' => { 'id' => 'fd-del-old', 'deleted_at' => 10.days.ago } })
      seed_item(object, 'fd-del-new', { 'de' => { 'id' => 'fd-del-new', 'deleted_at' => Time.zone.now } })
      processed = []

      object.stub(:last_successful_try, 5.days.ago) do
        SUBJECT.delete_data(
          utility_object: object,
          iterator: filter_object_iterator,
          data_processor: collecting_processor(processed),
          options: { import: { name: source_type } }
        )
      end

      processed.flat_map { |p| p[:raw_data].map(&:external_id) }.sort
    end

    # [#51777] full_delta narrows the delete step the same way it narrows the import: bulk_mark_deleted
    # writes deleted_at once, so a marker older than the last successful try is never re-processed.
    test 'delete_data in full_delta mode processes only items flagged deleted since the last successful try' do
      assert_equal ['fd-del-new'], deleted_ids_by_mode(:full_delta, 'ift_full_delta_delete')
    end

    test 'delete_data in full mode processes items flagged deleted before the last successful try' do
      assert_equal ['fd-del-new', 'fd-del-old'], deleted_ids_by_mode(:full, 'ift_full_mode_delete')
    end

    test 'import_all processes the whole dump without locale' do
      object = utility_object('ift_all')
      seed_item(object, 'ia-1', { 'de' => { 'id' => 'ia-1', 'name' => 'eins' }, 'en' => { 'id' => 'ia-1', 'name' => 'one' } })
      processed = []

      SUBJECT.import_all(
        utility_object: object,
        iterator: legacy_iterator,
        data_processor: collecting_processor(processed),
        options: { import: { name: 'all' } }
      )

      assert_equal 1, processed.size
      assert_nil processed.first[:locale]
      assert_equal 'eins', processed.first[:raw_data].dig('de', 'name')
      assert_equal 'one', processed.first[:raw_data].dig('en', 'name')
    end

    test 'import_paging processes each external_id separately' do
      object = utility_object('ift_paging')
      seed_item(object, 'pg-1', { 'de' => { 'id' => 'pg-1', 'name' => 'eins' } })
      seed_item(object, 'pg-2', { 'de' => { 'id' => 'pg-2', 'name' => 'zwei' } })
      processed = []

      SUBJECT.import_paging(
        utility_object: object,
        iterator: legacy_iterator,
        data_processor: collecting_processor(processed),
        options: { import: { name: 'paging' } }
      )

      assert_equal 2, processed.size
      assert_equal [:de], processed.pluck(:locale).uniq
      assert_equal ['eins', 'zwei'], processed.map { |p| p[:raw_data]['name'] }.sort
    end

    test 'aggregate_to_collection calls iterator with locales and output_collection' do
      object = utility_object('ift_aggregate')
      received = []
      iterator = lambda do |mongo_item, locales, output_collection|
        received << { collection_name: mongo_item.collection_name, locales:, output_collection: }
        []
      end

      SUBJECT.aggregate_to_collection(
        utility_object: object,
        iterator:,
        options: { import: { name: 'aggregate', output_collection: 'aggregated_things' } }
      )

      assert_equal 1, received.size
      assert_equal [:de], received.first[:locales]
      assert_equal 'aggregated_things', received.first[:output_collection]
      assert_equal 'ift_aggregate', received.first[:collection_name].to_s
    end

    test 'aggregate_collection calls aggregation_function with merged options' do
      object = utility_object('ift_aggregate_fn')
      received = []
      aggregation_function = lambda do |mongo_item, logging, utility_object, options|
        received << { mongo_item:, logging:, utility_object:, options: }
        []
      end

      SUBJECT.aggregate_collection(
        object,
        aggregation_function,
        { import: { name: 'aggregate' }, download: { name: 'download step' } }
      )

      assert_equal 1, received.size
      assert_equal object, received.first[:utility_object]
      assert_equal 'download step', received.first[:options][:download_name]
      assert_equal 'ift_aggregate_fn', received.first[:options][:phase_name].to_s
    end

    test 'logging_without_mongo returns processor result and logs phases' do
      logger = DcImportFunctionsRecordingLogger.new
      dummy_object = DcImportFunctionsDummyUtilityObject.new(logger)
      received = []
      data_processor = lambda do |utility_object, options|
        received << [utility_object, options]
        7
      end

      result = SUBJECT.logging_without_mongo(utility_object: dummy_object, data_processor:, options: { import: { name: 'plain' } })

      assert_equal 7, result
      assert_equal [[dummy_object, { import: { name: 'plain' } }]], received
      assert_equal [:phase_started, 'dummy step'], logger.calls.first

      phase_finished = logger.calls.find { |call| call[0] == :phase_finished }

      assert_equal 'dummy step', phase_finished[1]
      assert_equal 7, phase_finished[2]
      assert_equal [:close], logger.calls.last
    end

    test 'import_sequential supports the aggregate iterator type' do
      object = utility_object('ift_seq_aggregate')
      seed_item(object, 'agg-1', { 'de' => { 'id' => 'agg-1', 'name' => 'eins' } })
      processed = []
      aggregate_iterator = ->(mongo_item, _locale, _source_filter) { mongo_item.collection.aggregate([{ '$match' => {} }]) }

      SUBJECT.import_sequential(
        utility_object: object,
        iterator: aggregate_iterator,
        data_processor: collecting_processor(processed),
        options: { import: { name: 'sequential', iterator_type: 'aggregate' } }
      )

      assert_equal 1, processed.size
    end

    test 'import_sequential logs a failed phase and re-raises processor errors' do
      object = utility_object('ift_seq_error')
      seed_item(object, 'serr-1', { 'de' => { 'id' => 'serr-1', 'name' => 'eins' } })
      failing = ->(**) { raise 'processor boom' }

      ActiveSupport::Notifications.stub(:instrument, ->(*_args, **_kwargs, &block) { block&.call }) do
        assert_raises(RuntimeError) do
          SUBJECT.import_sequential(utility_object: object, iterator: legacy_iterator, data_processor: failing, options: { import: { name: 'sequential' } })
        end
      end
    end

    test 'import_sequential fails a step whose page was killed at its page timeout' do
      object = utility_object('ift_seq_page_killed')
      seed_item(object, 'kill-1', { 'de' => { 'id' => 'kill-1', 'name' => 'eins' } })
      killed_page = ->(*, **) {}

      error = Rails.env.stub(:test?, false) do
        SUBJECT.stub(:run_page_process, killed_page) do
          assert_raises(DataCycleCore::Generic::Common::Error::ImporterError) do
            SUBJECT.import_sequential(utility_object: object, iterator: legacy_iterator, data_processor: collecting_processor([]), options: { import: { name: 'sequential' }, page_timeout: 5 })
          end
        end
      end

      assert_includes error.message, 'page did not finish within 5 s and was killed (default_options.page_timeout)'
    end

    test 'import_sequential runs a paged step under the page timeout and an aggregate step without one' do
      object = utility_object('ift_seq_page_timeouts')
      seed_item(object, 'pto-1', { 'de' => { 'id' => 'pto-1', 'name' => 'eins' } })
      aggregate_iterator = ->(mongo_item, _locale, _source_filter) { mongo_item.collection.aggregate([{ '$match' => {} }]) }
      timeouts = []
      finished_page = lambda do |timeout, progress:|
        timeouts << timeout
        [{ count: progress.call, timestamp: Time.current, error: nil }, struct_double(success?: true)]
      end

      Rails.env.stub(:test?, false) do
        SUBJECT.stub(:run_page_process, finished_page) do
          SUBJECT.import_sequential(utility_object: object, iterator: legacy_iterator, data_processor: collecting_processor([]), options: { import: { name: 'paged' } })
          SUBJECT.import_sequential(utility_object: object, iterator: aggregate_iterator, data_processor: collecting_processor([]), options: { import: { name: 'aggregate', iterator_type: 'aggregate' } })
        end
      end

      assert_equal [DataCycleCore::Generic::Common::ImportFunctionsHelper::PAGE_TIMEOUT, nil], timeouts
    end

    test 'await_page_process returns what a page process reported and how it exited' do
      pid, read = fork_with_pipe do |write|
        write.write('report')
        exit!(3)
      end

      output, status = SUBJECT.await_page_process(pid, read, 10)

      assert_equal 'report', output
      assert_equal 3, status.exitstatus
    ensure
      read&.close
    end

    test 'await_page_process kills a page process still running at the deadline' do
      pid, read = fork_with_pipe { sleep }

      assert_nil SUBJECT.await_page_process(pid, read, 0.2)
      assert_raises(Errno::ECHILD) { Process.waitpid(pid, Process::WNOHANG) }
    ensure
      read&.close
    end

    test 'await_page_process kills a page process that reported but never exits' do
      pid, read = fork_with_pipe do |write|
        write.write('report')
        write.close
        sleep
      end

      assert_nil SUBJECT.await_page_process(pid, read, 0.2)
      assert_raises(Errno::ECHILD) { Process.waitpid(pid, Process::WNOHANG) }
    ensure
      read&.close
    end

    test 'await_page_process waits without a deadline when given no timeout' do
      pid, read = fork_with_pipe do |write|
        sleep(0.2)
        write.write('report')
      end

      output, status = SUBJECT.await_page_process(pid, read, nil)

      assert_equal 'report', output
      assert_predicate status, :success?
    ensure
      read&.close
    end

    test 'run_page_process reports how far a page got' do
      count = 0
      report, status = SUBJECT.run_page_process(10, progress: -> { count }) do
        skip_inherited_at_exit_handlers
        count = 7
      end

      assert_equal 7, report[:count]
      assert_nil report[:error]
      assert_predicate status, :success?
    end

    test 'run_page_process reports the error a page failed with' do
      report, status = SUBJECT.run_page_process(10, progress: -> { 3 }) do
        skip_inherited_at_exit_handlers
        raise ArgumentError, 'broken item'
      end

      assert_equal 3, report[:count]
      assert_instance_of ArgumentError, report[:error]
      assert_equal 'broken item', report[:error].message
      assert_not_predicate status, :success?
    end

    test 'import_all injects credential keys and logs partial progress' do
      object = utility_object('ift_all_credentials')
      object.with_mongodb do
        object.source_object.with(object.source_type) do |mongo_item|
          item = mongo_item.find_or_initialize_by(external_id: 'creds-1')
          item.dump = { 'de' => { 'id' => 'creds-1', 'name' => 'eins' } }
          item.external_system = { 'credential_keys' => ['k1'] }
          item.save!
        end
      end
      processed = []

      SUBJECT.stub(:logging_delta, 1) do
        SUBJECT.import_all(utility_object: object, iterator: legacy_iterator, data_processor: collecting_processor(processed), options: { import: { name: 'all' } })
      end

      assert_equal(['k1'], processed.first[:raw_data].dig('de', 'dc_credential_keys'))
    end

    test 'import_paging triggers garbage collection every ten items' do
      object = utility_object('ift_paging_gc')
      (1..10).each { |i| seed_item(object, "pgc-#{i}", { 'de' => { 'id' => "pgc-#{i}", 'name' => "name #{i}" } }) }
      processed = []

      SUBJECT.import_paging(utility_object: object, iterator: legacy_iterator, data_processor: collecting_processor(processed), options: { import: { name: 'paging' } })

      assert_equal 10, processed.size
    end
    # The five tests below cover the `external_key_path` projection (`Criteria#only`) of import_bulk and
    # delete_data — the two call sites of `.only` in the gem — against a real Mongo.
    #
    # Reading a field the projection dropped raises a different class per Mongoid major
    # (ActiveModel::MissingAttributeError up to 8.x, Mongoid::Errors::AttributeNotLoaded from 9.0), so
    # the error tests assert the observable contract — the processor ran, its error reached phase_failed
    # and propagated — rather than the class or the message. Both rescues only need a StandardError.
    #
    # Mongoid 9 flips `legacy_readonly`, which lands on exactly these documents: `destroy` and `delete`
    # on a projected one would proceed where 8.1 raised. Both steps mark the batch `readonly!` to keep
    # that a raise, and `assert_projected_batch_is_readonly` is called once per step to hold them to it.

    # Both projection tests differ only in the step, the collection suffix, the import name, the seeded
    # keys and (for delete_data) the `deleted_at` the delete filter needs and the projection keeps, so
    # they share a body.
    def assert_hands_processor_projected_documents(step, name:, keys:, seed_extra: {}, projected: ['id'])
      object = utility_object("ift_#{name}_projection")
      keys.each_with_index { |key, i| seed_item(object, key, { 'de' => { 'id' => key, 'name' => "n#{i}" }.merge(seed_extra) }) }
      processed = []

      SUBJECT.public_send(
        step,
        utility_object: object,
        iterator: legacy_iterator,
        data_processor: collecting_processor(processed),
        options: { import: { name:, external_key_path: 'id' } }
      )

      assert_equal 1, processed.size
      assert_equal [:de], processed.pluck(:locale)

      # read after the size assertion above, so an empty batch is reported as such instead of dying on
      # `nil` here. `dump` is indexed with the Symbol the step yielded (`each_locale` yields
      # `locale.to_sym`), which is how every consumer reads it — and it is the Symbol lookup that leans
      # on `BSON::Document` coercing String keys, so it breaks loudly if `dump` stops demongoizing to one.
      locale = processed.first[:locale]
      raw_data = processed.first[:raw_data]

      projected_external_keys = raw_data.filter_map { |item| item.dump[locale]&.dig('id') }
      projected_dump_keys = raw_data.map { |item| item.dump[locale]&.keys }
      projected_attribute_keys = raw_data.map { |item| item.attributes.keys }

      assert_equal keys, projected_external_keys.sort
      assert_equal [projected] * keys.size, projected_dump_keys
      assert_equal [['_id', 'dump']] * keys.size, projected_attribute_keys
    end

    # The error tests differ the same way. The control run stays inside the `init_logging` stub so it
    # does not open the real import log or emit a Turbo broadcast for a result nothing asserts on.
    def assert_projection_drop_reaches_phase_failed(step, name:, key:, seed_extra: {})
      object = utility_object("ift_#{name}_projection_error")
      seed_item(object, key, { 'de' => { 'id' => key, 'name' => 'eins' }.merge(seed_extra) })
      logger = DcImportFunctionsRecordingLogger.new
      projected = []
      control_projected = []

      # wrapped in a lambda: the recording logger answers `call` through method_missing, so handing it to
      # stub directly would make minitest invoke it instead of returning it
      error = object.stub(:init_logging, ->(_type) { logger }) do
        raised = assert_raises(StandardError) do
          SUBJECT.public_send(
            step,
            utility_object: object,
            iterator: legacy_iterator,
            data_processor: external_id_reading_processor(projected),
            options: { import: { name:, external_key_path: 'id' } }
          )
        end

        # control: without the projection the very same processor succeeds, which is what ties the
        # failure above to the dropped field rather than to the processor itself. It collects into its
        # own array so the assertions below stay tied to the projected run alone.
        assert_nothing_raised do
          SUBJECT.public_send(
            step,
            utility_object: object,
            iterator: legacy_iterator,
            data_processor: external_id_reading_processor(control_projected),
            options: { import: { name: } }
          )
        end

        raised
      end
      phase_failed = logger.calls.find { |call| call[0] == :phase_failed }

      # the projection itself produced the document — the error came from reading the field it dropped,
      # not from the query failing before the processor ever ran
      assert_equal [1], projected
      assert_equal error, phase_failed&.at(1)
      assert_equal [1], control_projected
    end

    # The invariant the block comment above states: a projected document must not be destroyable.
    # Without the `readonly!` in the step this passes on Mongoid 8 and fails on 9.
    def assert_projected_batch_is_readonly(step, name:, key:, seed_extra: {})
      object = utility_object("ift_#{name}_readonly")
      seed_item(object, key, { 'de' => { 'id' => key, 'name' => 'eins' }.merge(seed_extra) })
      destroy_results = []

      SUBJECT.public_send(
        step,
        utility_object: object,
        iterator: legacy_iterator,
        data_processor: lambda { |raw_data:, **|
          raw_data.each do |item|
            item.destroy
            destroy_results << :destroyed
          rescue StandardError => e
            destroy_results << e.class
          end
          raw_data.size
        },
        options: { import: { name:, external_key_path: 'id' } }
      )

      assert_equal [Mongoid::Errors::ReadonlyDocument], destroy_results
    end

    test 'import_bulk hands the processor documents projected to the external key path' do
      assert_hands_processor_projected_documents(:import_bulk, name: 'bulk', keys: ['bulk-1', 'bulk-2'])
    end

    test 'delete_data hands the processor documents projected to the external key path and the delete marker' do
      assert_hands_processor_projected_documents(
        :delete_data, name: 'delete', keys: ['del-1', 'del-2'], seed_extra: { 'deleted_at' => Time.zone.now }, projected: ['id', 'deleted_at']
      )
    end

    # DeleteContentsSafe tells by these markers whether the source still delivers a key in another locale
    test 'delete_data projects the raw items to the external key and the delete markers of every locale' do
      object = utility_object('ift_delete_markers', locales: [:en], mode: :full)
      seed_item(object, 'dm-translated', { 'de' => { 'id' => 'dm-translated', 'name' => 'eins' }, 'en' => { 'id' => 'dm-translated', 'name' => 'one', 'deleted_at' => Time.zone.now } })
      seed_item(object, 'dm-document', { 'deleted_at' => Time.zone.now, 'en' => { 'id' => 'dm-document', 'name' => 'two' } })
      processed = []

      SUBJECT.delete_data(
        utility_object: object,
        iterator: filter_object_iterator,
        data_processor: collecting_processor(processed),
        options: { import: { name: 'ift_delete_markers', external_key_path: 'id' } }
      )

      dumps = processed.sole[:raw_data].to_h { |data| [data.dump.dig('en', 'id'), data.dump] }

      assert_equal({}, dumps['dm-translated']['de'])
      assert_equal(['deleted_at', 'id'], dumps['dm-translated']['en'].keys.sort)
      assert_equal(['deleted_at', 'en'], dumps['dm-document'].keys.sort)
    end

    test 'import_bulk logs a failed phase and re-raises when the processor reads a field the projection dropped' do
      assert_projection_drop_reaches_phase_failed(:import_bulk, name: 'bulk', key: 'bulk-err-1')
    end

    test 'delete_data logs a failed phase and re-raises when the processor reads a field the projection dropped' do
      assert_projection_drop_reaches_phase_failed(
        :delete_data, name: 'delete', key: 'del-err-1', seed_extra: { 'deleted_at' => Time.zone.now }
      )
    end

    test 'import_bulk hands the processor a batch that cannot be destroyed' do
      assert_projected_batch_is_readonly(:import_bulk, name: 'bulk', key: 'bulk-ro-1')
    end

    test 'delete_data hands the processor a batch that cannot be destroyed' do
      assert_projected_batch_is_readonly(
        :delete_data, name: 'delete', key: 'del-ro-1', seed_extra: { 'deleted_at' => Time.zone.now }
      )
    end
  end
end
