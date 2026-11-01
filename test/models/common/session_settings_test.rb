# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Common
    class SessionSettingsTest < DataCycleCore::TestCases::ActiveSupportTestCase
      test 'applies the settings for the block and restores the previous values after it' do
        before = timeouts

        inside = SessionSettings.with(connection, statement_timeout: 0, lock_timeout: '5s') { timeouts }

        assert_equal ['0', '5s'], inside
        assert_equal before, timeouts
      end

      test 'restores the previous values when the block raises' do
        before = timeouts

        assert_raises(RuntimeError) do
          SessionSettings.with(connection, statement_timeout: 0, lock_timeout: '5s') { raise 'failed' }
        end
        assert_equal before, timeouts
      end

      private

      def connection
        ActiveRecord::Base.connection
      end

      def timeouts
        connection.select_rows("SELECT current_setting('statement_timeout'), current_setting('lock_timeout')").first
      end
    end
  end
end
