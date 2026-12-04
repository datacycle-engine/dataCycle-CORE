# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ExternalSystemSearchTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @local_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
      @remote_system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system')
      @no_source = create_content('Artikel', { name: 'AAA' })
      @from_local = create_content('Artikel', { name: 'Bergfex1', external_key: 'bergfex1', external_source_id: @local_system.id })
      @article = create_content('Artikel', { name: 'Pimcore1', external_key: 'pimcore1', external_source_id: @remote_system.id })
    end

    def not_search(ids, type)
      DataCycleCore::Filter::Search.new.not_external_system(ids, type).pluck(:id).sort
    end

    def search(filter, *)
      DataCycleCore::Filter::Search.new.public_send(filter, *).pluck(:id).sort
    end

    test 'find external_system by external_source_id in thing' do
      assert_equal(1, DataCycleCore::Filter::Search.new(locale: :de).external_system(@local_system.id).count)
      assert_equal(1, DataCycleCore::Filter::Search.new.external_system(@local_system.id, 'import').count)
    end

    test 'find external_system data by related external_system_sync' do
      external_thing_data = { 'key_1' => 'value_1' }
      @article.add_external_system_data(@local_system, external_thing_data, 'success', 'duplicate')

      assert_equal(1, DataCycleCore::Filter::Search.new.external_system(@local_system.id, 'duplicate').count)
      assert_equal(0, DataCycleCore::Filter::Search.new.external_system(@local_system.id, 'export').count)
      assert_equal(2, DataCycleCore::Filter::Search.new.external_system(@local_system.id, 'all').count)
    end

    test 'find external_system data  for exported data by external_system_sync entries' do
      external_thing_data = { 'key_1' => 'value_1' }
      @article.add_external_system_data(@local_system, external_thing_data)

      assert_equal(1, DataCycleCore::Filter::Search.new.external_system(@local_system.id, 'export').count)
      assert_equal(0, DataCycleCore::Filter::Search.new.external_system(@local_system.id, 'duplicate').count)
      assert_equal(2, DataCycleCore::Filter::Search.new.external_system(@local_system.id, 'all').count)
    end

    # The negative mode was covered only by a smoke test against a fabricated uuid
    # (filter_common_coverage_test.rb), which asserts nothing about which rows it drops.
    test 'not_external_system drops the contents whose sync carries the requested type' do
      @article.add_external_system_data(@local_system, { 'key_1' => 'value_1' }, 'success', 'export')

      assert_equal([@no_source.id, @from_local.id].sort, not_search(@local_system.id, 'export'))
      # Content::ExternalData#external_system_sync_by_system keeps one row per content and system, so
      # the export above is also the only row the duplicate mode sees - and it does not match.
      assert_equal([@no_source.id, @from_local.id, @article.id].sort, not_search(@local_system.id, 'duplicate'))
    end

    # Type 'all' negates both halves at once: the external_system_syncs row and
    # things.external_source_id. A content that was never imported has a NULL external_source_id, and
    # `external_source_id NOT IN (...)` is NULL for it rather than true, so the nil branch is the only
    # thing keeping it in the result.
    test "not_external_system with type 'all' keeps the content that has no external source" do
      @article.add_external_system_data(@local_system, { 'key_1' => 'value_1' }, 'success', 'export')

      assert_equal([@no_source.id], not_search(@local_system.id, 'all'))
    end

    # Template filters name a system by identifier, as its id differs per instance (#52991).
    test 'external_source finds a system by its identifier, next to nil for manually created contents' do
      assert_equal([@from_local.id], search(:external_source, ['local-system']))
      assert_equal([@no_source.id, @from_local.id].sort, search(:external_source, ['nil', 'local-system']))
      assert_equal([@from_local.id, @article.id].sort, search(:external_source, [@remote_system.id, 'local-system']))
    end

    # An OR of EXISTS and NOT EXISTS probes twice per content: 2.6 s against 0.9 s on VTG.
    test "external_source with 'nil' runs as an anti-join" do
      sql = DataCycleCore::Filter::Search.new.external_source(['nil', 'local-system']).query.to_sql
      plan = DataCycleCore::Thing.connection.select_values("EXPLAIN #{sql}").join("\n")

      assert_includes(plan, 'Anti Join', plan)
      assert_not_includes(plan, 'SubPlan', plan)
    end

    test 'not_external_source finds a system by its identifier' do
      assert_equal([@no_source.id, @article.id].sort, search(:not_external_source, ['local-system']))
    end

    test "not_external_source with 'nil' keeps the imported contents only" do
      assert_equal([@from_local.id, @article.id].sort, search(:not_external_source, ['nil']))
      assert_equal([@article.id], search(:not_external_source, ['nil', 'local-system']))
    end

    # The path a template's stored_filter takes: parameters_from_hash maps external_source to the
    # external_system filter in 'import' mode, and apply runs it.
    test 'a stored filter finds a system by its identifier' do
      apply = ->(filter) { DataCycleCore::StoredFilter.new.parameters_from_hash([filter]).apply.pluck(:id).sort }

      assert_equal([@no_source.id, @from_local.id].sort, apply.call({ 'external_source' => ['nil', 'local-system'] }))
      assert_equal([@no_source.id, @article.id].sort, apply.call({ 'not_external_source' => ['local-system'] }))
    end

    test 'external_system finds a system by its identifier' do
      @article.add_external_system_data(@local_system, { 'key_1' => 'value_1' }, 'success', 'export')

      assert_equal([@from_local.id], search(:external_system, ['local-system']))
      assert_equal([@article.id], search(:external_system, ['local-system'], 'export'))
      assert_equal([@from_local.id, @article.id].sort, search(:external_system, ['local-system'], 'all'))
    end

    test 'not_external_system finds a system by its identifier' do
      @article.add_external_system_data(@local_system, { 'key_1' => 'value_1' }, 'success', 'export')

      assert_equal([@no_source.id, @article.id].sort, not_search(['local-system'], 'import'))
      assert_equal([@no_source.id, @from_local.id].sort, not_search(['local-system'], 'export'))
      assert_equal([@no_source.id], not_search(['local-system'], 'all'))
    end

    # An unknown identifier resolves to no id at all. The export and all modes must not read that empty
    # list as "any system", or the existing export sync below would let the article through.
    test 'an identifier no system carries selects nothing' do
      @article.add_external_system_data(@local_system, { 'key_1' => 'value_1' }, 'success', 'export')

      assert_equal([], search(:external_source, ['unknown-system']))
      assert_equal([@no_source.id], search(:external_source, ['nil', 'unknown-system']))
      assert_equal([], search(:external_system, ['unknown-system'], 'export'))
      assert_equal([], search(:external_system, ['unknown-system'], 'all'))
      assert_equal([@no_source.id, @from_local.id, @article.id].sort, search(:not_external_source, ['unknown-system']))
      assert_equal([@no_source.id, @from_local.id, @article.id].sort, not_search(['unknown-system'], 'export'))
      assert_equal([@no_source.id, @from_local.id, @article.id].sort, not_search(['unknown-system'], 'all'))
    end
  end
end
