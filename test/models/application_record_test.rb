# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ApplicationRecordTest < DataCycleCore::TestCases::ActiveSupportTestCase
    # a database session of its own, as another request has, outside the test's transaction
    def with_another_session
      config = DataCycleCore::ApplicationRecord.connection_db_config.configuration_hash
      session = PG.connect(host: config[:host], port: config[:port], dbname: config[:database], user: config[:username], password: config[:password])
      yield session
    ensure
      session&.close
    end

    test 'one_at_a_time holds the lock on namespace and key while the block runs, and only that one' do
      taken = with_another_session do |other|
        DataCycleCore::ApplicationRecord.one_at_a_time('Namespace', 'key') do
          ['key', 'another key'].map { |key| other.exec_params('SELECT pg_try_advisory_lock(hashtext($1), hashtext($2))', ['Namespace', key]).getvalue(0, 0) }
        end
      end

      assert_equal ['f', 't'], taken
    end
  end
end
