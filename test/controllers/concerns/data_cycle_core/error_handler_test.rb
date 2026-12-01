# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Hardening for the intermittent RespondToMismatchError / DoubleRenderError:
  # once the response has already been rendered (e.g. an exception raised in an
  # `after_action`), the `rescue_from` handlers must not try to render/respond
  # again. Every responder short-circuits on `performed?`.
  #
  # Also covers which responder StatementInvalid reaches: a database that cannot run any statement
  # answers 503 and is reported, a stale process answers 503, a current one keeps the 400 that
  # blames the caller.
  class ErrorHandlerTest < DataCycleCore::TestCases::ActiveSupportTestCase
    class FakeController < ActionController::API
      include ActionController::MimeResponds
      include DataCycleCore::ErrorHandler

      def raise_given
        raise request.env['test.exception']
      end
    end

    UNIQUE_VIOLATION_SQL = 'CREATE TEMP TABLE error_handler_unique (id integer PRIMARY KEY); INSERT INTO error_handler_unique VALUES (1), (1)'

    setup do
      @controller = FakeController.new
    end

    def api_error_double
      struct_double(data: [])
    end

    # The exception Active Record raises for +sql+, with the PG error as its cause. The savepoint keeps
    # the failed statement from aborting the transaction the test runs in.
    def raised_by(sql)
      ActiveRecord::Base.transaction(requires_new: true) { ActiveRecord::Base.connection.execute(sql) }

      flunk("#{sql} did not raise")
    rescue ActiveRecord::StatementInvalid => e
      e
    end

    # Status and Retry-After of a JSON request whose action raised +exception+.
    def response_for(exception)
      env = Rack::MockRequest.env_for('/fake', 'HTTP_ACCEPT' => 'application/json', 'test.exception' => exception)
      status, headers, = FakeController.action(:raise_given).call(env)

      [status, headers['Retry-After']]
    end

    test 'respond_to based handlers do not respond once the response is performed' do
      @controller.stub(:performed?, true) do
        @controller.stub(:respond_to, ->(*) { flunk('respond_to must not run after the response is committed') }) do
          assert_nil @controller.send(:bad_request, ActionController::BadRequest.new)
          assert_nil @controller.send(:bad_request_error, struct_double(formatted_errors: []))
          assert_nil @controller.send(:not_found, ActiveRecord::RecordNotFound.new)
          assert_nil @controller.send(:conflict, ActiveRecord::RecordNotUnique.new('dup'))
          assert_nil @controller.send(:redirect_to_root_with_error, RuntimeError.new, :forbidden)
          assert_nil @controller.send(:user_interface_error, RuntimeError.new)
        end
      end
    end

    test 'render and head based handlers do not respond once the response is performed' do
      @controller.stub(:performed?, true) do
        @controller.stub(:render, ->(*) { flunk('render must not run after the response is committed') }) do
          @controller.stub(:head, ->(*) { flunk('head must not run after the response is committed') }) do
            assert_nil @controller.send(:bad_request_api_error, api_error_double)
            assert_nil @controller.send(:expired_content_api_error, api_error_double)
            assert_nil @controller.send(:not_acceptable)
            assert_nil @controller.send(:too_many_requests)
            assert_nil @controller.send(:service_unavailable, retry_after: 1)
          end
        end
      end
    end

    test 'the guard leaves the normal (not yet performed) path untouched' do
      head_calls = []

      @controller.stub(:performed?, false) do
        @controller.stub(:head, ->(*args) { head_calls << args }) do
          @controller.send(:too_many_requests)
        end
      end

      assert_equal 1, head_calls.size
    end

    test 'a stale process answers StatementInvalid with service unavailable' do
      head_calls = []

      @controller.stub(:performed?, false) do
        @controller.stub(:head, ->(*args) { head_calls << args }) do
          DataCycleCore::StaleProcess.stub(:stale?, true) do
            @controller.send(:statement_invalid, ActiveRecord::StatementInvalid.new)
          end
        end
      end

      assert_equal [[:service_unavailable, { 'Retry-After': DataCycleCore::StaleProcess::RETRY_AFTER }]], head_calls
    end

    test 'a current process still answers StatementInvalid as a bad request' do
      responded = false

      @controller.stub(:performed?, false) do
        @controller.stub(:respond_to, ->(*) { responded = true }) do
          @controller.stub(:head, ->(*) { flunk('a current process must not answer service unavailable') }) do
            DataCycleCore::StaleProcess.stub(:stale?, false) do
              @controller.send(:statement_invalid, ActiveRecord::StatementInvalid.new)
            end
          end
        end
      end

      assert responded
    end

    # Both are StatementInvalid subclasses, and Rails looks at an exception's cause only when no handler
    # matches the exception itself: they keep their own status only while the fallback is declared
    # before their handlers.
    test 'a statement timeout and a unique violation keep their own status next to the StatementInvalid fallback' do
      assert_equal [429, '60'], response_for(raised_by('SET LOCAL statement_timeout = 1; SELECT pg_sleep(1)'))
      assert_equal 409, response_for(raised_by(UNIQUE_VIOLATION_SQL)).first
    end

    test 'any other StatementInvalid of a current process still answers bad request' do
      DataCycleCore::StaleProcess.stub(:stale?, false) do
        assert_no_error_reported do
          assert_equal 400, response_for(raised_by('SELECT no_such_column FROM things LIMIT 1')).first
          assert_equal 400, response_for(raised_by("SELECT 'x'::uuid")).first
        end
      end
    end

    # PostGIS raises its internal_error (XX000) for invalid input: what a client sends as a geo filter.
    test 'an invalid geometry stays the bad request of the client' do
      DataCycleCore::StaleProcess.stub(:stale?, false) do
        assert_no_error_reported do
          assert_equal 400, response_for(raised_by(%(SELECT ST_GeomFromGeoJSON('{"type":"Foo","coordinates":[1,2]}')))).first
        end
      end
    end

    test 'a database that cannot run any statement answers service unavailable and is reported' do
      ['disk_full', 'out_of_memory', 'too_many_connections', 'io_error', 'admin_shutdown'].each do |condition|
        exception = raised_by("DO $$ BEGIN RAISE EXCEPTION '#{condition}' USING ERRCODE = '#{condition}'; END $$")

        assert_error_reported(ActiveRecord::StatementInvalid) do
          assert_equal [503, DataCycleCore::ErrorHandler::DATABASE_UNAVAILABLE_RETRY_AFTER.to_s], response_for(exception), condition
        end
      end
    end

    test 'a connection lost during the statement answers service unavailable and is reported' do
      assert_error_reported(ActiveRecord::ConnectionFailed) do
        assert_equal 503, response_for(ActiveRecord::ConnectionFailed.new('server closed the connection unexpectedly')).first
      end
    end
  end
end
