# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

module DataCycleCore
  # Redmine #52535: two writes that each pass the cycle check on their own - one moving A below B, the
  # other B below A - would close a cycle together. Each of them checks under the tree lock and holds
  # it to the end of its transaction, so the second one waits for the first and then sees its result.
  # A test's own savepoint rolls back with the lock, so every test starts without it.
  class ConceptTreeLockTest < DataCycleCore::TestCases::ActiveSupportTestCase
    test 'a move checks for a cycle under the tree lock and holds it for the rest of its transaction' do
      scheme = DataCycleCore::ConceptScheme.create!(name: "Tree Lock #{SecureRandom.hex(4)}")
      concept = scheme.create_concept('A')
      new_parent = scheme.create_concept('B')

      assert_not tree_lock_taken?

      locked_at_check = []
      concept.stub(:ensure_outside_subtree!, ->(_target_id) { locked_at_check << tree_lock_taken? }) do
        concept.move_to_scheme(new_parent.id, scheme.id)
      end

      assert_equal [true], locked_at_check
      assert_predicate self, :tree_lock_taken?
    end

    test 'a merge checks for a cycle under the tree lock and holds it for the rest of its transaction' do
      scheme = DataCycleCore::ConceptScheme.create!(name: "Tree Lock #{SecureRandom.hex(4)}")
      source = scheme.create_concept('A')
      target = scheme.create_concept('B')

      assert_not tree_lock_taken?

      locked_at_check = []
      source.stub(:ensure_outside_subtree!, ->(_target_id) { locked_at_check << tree_lock_taken? }) do
        source.merge_with(target)
      end

      assert_equal [true], locked_at_check
      assert_predicate self, :tree_lock_taken?
    end

    test 'a bulk import checks its batch for a cycle under the tree lock' do
      scheme = DataCycleCore::ConceptScheme.create!(name: "Tree Lock #{SecureRandom.hex(4)}", external_system: DataCycleCore::ExternalSystem.find_by(identifier: 'local-system'))

      locked_at_check = []
      DataCycleCore::Concept.stub(:ensure_acyclic!, ->(_concept_ids) { locked_at_check << tree_lock_taken? }) do
        scheme.upsert_all_external_concepts([{ external_key: 'lock:a', name: 'A' }])
      end

      assert_equal [true], locked_at_check
    end

    # ImportClassifications re-imports every node through move_to_scheme
    test 'a move that changes neither parent nor scheme takes no tree lock' do
      scheme = DataCycleCore::ConceptScheme.create!(name: "Tree Lock #{SecureRandom.hex(4)}")
      parent = scheme.create_concept('A')
      concept = scheme.create_concept('A', 'B')

      concept.move_to_scheme(parent.id, scheme.id)

      assert_not tree_lock_taken?
    end

    # dc-sync, geoshape and the other importers call move_to_scheme under database.yml's timeout,
    # while a bulk import holds the lock for its whole statement
    test 'a caller waits for the tree lock beyond its statement_timeout' do
      with_another_session do |holder|
        holder.exec_params('SELECT pg_advisory_lock(hashtext($1), hashtext($2))', DataCycleCore::Concept::TREE_CHANGE_LOCK)
        release = Thread.new do
          sleep 0.5
          holder.exec_params('SELECT pg_advisory_unlock(hashtext($1), hashtext($2))', DataCycleCore::Concept::TREE_CHANGE_LOCK)
        end

        ActiveRecord::Base.transaction(requires_new: true) do
          ActiveRecord::Base.connection.execute("SET LOCAL statement_timeout = '200ms'")

          assert_equal(:changed, DataCycleCore::Concept.one_tree_change_at_a_time { :changed })

          raise ActiveRecord::Rollback
        end
      ensure
        release&.join
      end
    end

    # the classification administration caps its lock waits this way (ConceptTreeChangeActions)
    test 'a caller with a lock_timeout gives up on the tree lock with LockWaitTimeout' do
      with_another_session do |holder|
        holder.exec_params('SELECT pg_advisory_lock(hashtext($1), hashtext($2))', DataCycleCore::Concept::TREE_CHANGE_LOCK)

        ActiveRecord::Base.transaction(requires_new: true) do
          ActiveRecord::Base.connection.execute("SET LOCAL lock_timeout = '200ms'")

          assert_raises(ActiveRecord::LockWaitTimeout) { DataCycleCore::Concept.one_tree_change_at_a_time { nil } }

          raise ActiveRecord::Rollback
        end
      end
    end

    test 'the work under the tree lock runs without a statement_timeout' do
      assert_equal('0', DataCycleCore::Concept.one_tree_change_at_a_time { ActiveRecord::Base.connection.select_value('SHOW statement_timeout') })
    end

    private

    # a database session of its own, as another request has, outside the test's transaction
    def with_another_session
      config = DataCycleCore::ApplicationRecord.connection_db_config.configuration_hash
      session = PG.connect(host: config[:host], port: config[:port], dbname: config[:database], user: config[:username], password: config[:password])
      yield session
    ensure
      session&.close
    end

    # @return [Boolean] whether the tree lock is taken - asked from another session, since the one
    #   holding an advisory lock can always take it once more
    def tree_lock_taken?
      with_another_session do |other|
        other.exec_params('SELECT pg_try_advisory_xact_lock(hashtext($1), hashtext($2))', DataCycleCore::Concept::TREE_CHANGE_LOCK).getvalue(0, 0) == 'f'
      end
    end
  end
end
