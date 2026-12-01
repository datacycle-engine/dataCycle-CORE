# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Coverage for the Filter::Common::{Classification,Geo,User} mixin modules.
  # These build Arel fragments on the Search query; calling them on a real
  # Search instance exercises the builder branches (the result is a Search, so
  # asserting it responds to :count is enough — no matching data is required).
  class FilterCommonCoverageTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include ActiveSupport::Testing::TimeHelpers

    UUID = '11111111-1111-1111-1111-111111111111'

    def search
      DataCycleCore::Filter::Search.new(locale: :de)
    end

    def admin_id
      DataCycleCore::User.find_by(email: 'admin@datacycle.at')&.id
    end

    # ---------- Filter::Common::Classification ----------

    test 'classification alias-id filter variants build executable queries' do
      [
        :concept_ids_without_subtree_with_related,
        :not_concept_ids_without_subtree_with_related,
        :concept_ids_related,
        :not_concept_ids_related
      ].each do |method|
        assert_equal(0, search.public_send(method, [UUID]).count)
        assert_respond_to(search.public_send(method, nil), :count) # blank guard returns self
      end
    end

    test 'classification path filters resolve aliases and build queries' do
      assert_kind_of(Integer, search.with_classification_paths(['Tags > Tag 3']).count)
      assert_kind_of(Integer, search.not_with_classification_paths(['Tags > Tag 3']).count)
      assert_respond_to(search.with_classification_paths(nil), :count) # blank guard
    end

    test 'not_with_classification_aliases_and_treename validates definition and builds' do
      assert_kind_of(Integer, search.not_with_classification_aliases_and_treename({ 'treeLabel' => 'Tags', 'aliases' => ['Tag 3'] }).count)
      assert_respond_to(search.not_with_classification_aliases_and_treename(nil), :count) # blank guard
      assert_raises(StandardError) { search.not_with_classification_aliases_and_treename({ 'aliases' => ['x'] }) }
      assert_raises(StandardError) { search.not_with_classification_aliases_and_treename({ 'treeLabel' => 'Tags' }) }
    end

    test 'user_group_classifications filters by user group membership' do
      assert_kind_of(Integer, search.user_group_classifications(admin_id).count)
      assert_respond_to(search.user_group_classifications(nil), :count) # nil guard
    end

    # ---------- Filter::Common::Date ----------

    # #50369: relative date bounds must be resolved to absolute literals in Ruby, keeping the
    # relative_date(jsonb) SQL function out of Ruby-built queries (it is retained in the DB for Grafana).
    test 'relative date filter bounds resolve to Ruby-computed literals, not the relative_date SQL function' do
      travel_to Time.zone.local(2026, 7, 1, 12, 0, 0) do
        value = {
          'from' => { 'n' => 0, 'unit' => 'day', 'mode' => 'p' },
          'until' => { 'n' => 10, 'unit' => 'day', 'mode' => 'p' }
        }
        sql = search.validity_period(value).to_sql

        assert_not_includes(sql, 'relative_date(', 'expected relative dates to be computed in Ruby')
        assert_includes(sql, "CAST('#{Time.zone.now.iso8601}' AS timestamp with time zone)")
        assert_includes(sql, "CAST('#{10.days.from_now.iso8601}' AS timestamp with time zone)")
      end
    end

    # #49708: APIv4 hands the bounds over with symbol keys and may mix an absolute with a relative one.
    test 'date_from_filter_object resolves each bound on its own, whatever the key type' do
      travel_to Time.zone.local(2026, 7, 1, 12, 0, 0) do
        from, to = DataCycleCore::Filter::Common::Date.date_from_filter_object({ min: '2026-06-01', max: { n: 7, unit: 'day', mode: 'p' } })

        assert_equal(::Date.new(2026, 6, 1), from)
        assert_equal(7.days.from_now, to)
      end
    end

    # A date-only bound covers its whole day, so "from now until today" is not inverted at 14:00.
    test 'date_from_filter_object compares the bounds at the day boundaries the query uses' do
      travel_to Time.zone.local(2026, 7, 1, 14, 0, 0) do
        from, to = DataCycleCore::Filter::Common::Date.date_from_filter_object({ min: { n: 0, mode: 'p' }, max: '2026-07-01' })

        assert_equal(Time.zone.now, from)
        assert_equal(::Date.new(2026, 7, 1), to)

        assert_raises(DataCycleCore::Error::Filter::DateFilterRangeError) do
          DataCycleCore::Filter::Common::Date.date_from_filter_object({ min: { n: 0, mode: 'p' }, max: '2026-06-30' })
        end
      end
    end

    test 'resolve_relative_bounds replaces relative bounds by absolute times and keeps the rest' do
      travel_to Time.zone.local(2026, 7, 1, 12, 0, 0) do
        filter = {
          schedule: { in: { min: { n: 7, unit: 'day', mode: 'p' }, max: '2026-07-31' } },
          attribute: { width: { in: { min: 3 } } },
          union: [{ schedule: { in: { max: { n: 1, unit: 'week' } } } }]
        }.with_indifferent_access

        resolved = DataCycleCore::Filter::Common::Date.resolve_relative_bounds(filter)

        assert_equal(7.days.from_now.iso8601, resolved.dig(:schedule, :in, :min))
        assert_equal('2026-07-31', resolved.dig(:schedule, :in, :max))
        assert_equal(3, resolved.dig(:attribute, :width, :in, :min))
        assert_equal(1.week.ago.iso8601, resolved.dig(:union, 0, :schedule, :in, :max))
      end
    end

    # ---------- Filter::Common::Geo ----------

    test 'geo_filter and not_geo_filter dispatch by type and reject unknown filters' do
      assert_kind_of(Integer, search.geo_filter(['point'], 'geo_type').count)
      assert_kind_of(Integer, search.not_geo_filter(['point'], 'geo_type').count)
      assert_raises(DataCycleCore::Error::Filter::UnknownFilterMethodError) { search.geo_filter(nil, 'definitely_not_a_filter') }
      assert_raises(DataCycleCore::Error::Filter::UnknownFilterMethodError) { search.not_geo_filter(nil, 'definitely_not_a_filter') }
    end

    test 'geo_type and not_geo_type build queries per geometry type and for any' do
      assert_kind_of(Integer, search.geo_type(['point', 'line', 'polygon']).count)
      assert_kind_of(Integer, search.not_geo_type(['point', 'line', 'polygon']).count)
      assert_kind_of(Integer, search.geo_type(['any']).count)
      assert_kind_of(Integer, search.not_geo_type(['any']).count)
      assert_respond_to(search.geo_type([]), :count) # blank guard
    end

    test 'geo_radius builds a subquery from a geojson geometry' do
      # build-only (no #count) – avoids executing PostGIS on the encoded geometry
      assert_respond_to(search.geo_radius({ 'geom' => '{"type":"Point","coordinates":[11.0,46.0]}', 'distance' => '5', 'unit' => 'km' }), :count)
    end

    test 'within_shape decodes an encoded polyline line value' do
      assert_respond_to(search.within_shape({ 'line' => '_ibE_seK_seK_seK' }), :count)
    end

    # ---------- Filter::Common::User ----------

    test 'shared_with handles a user without data links' do
      assert_kind_of(Integer, search.shared_with([admin_id]).count)
      assert_respond_to(search.shared_with(nil), :count) # blank guard
    end

    test 'shared_by_collection_user_shares aggregates shared collections' do
      assert_kind_of(Integer, search.shared_by_collection_user_shares([admin_id]).count)
      assert_respond_to(search.shared_by_collection_user_shares(nil), :count) # blank guard
    end

    test 'shared_by_watch_list_shares builds an exists subquery' do
      assert_respond_to(search.shared_by_watch_list_shares([admin_id]), :count)
      assert_respond_to(search.shared_by_watch_list_shares(nil), :count) # blank guard
    end

    # ---------- Filter::Common::Union ----------

    test 'not_union_filter_ids builds an executable query for unknown collections' do
      assert_equal(0, search.not_union_filter_ids([UUID]).count)
    end

    test 'content_ids and not_content_ids resolve non-uuid ids via the slug subquery' do
      assert_equal(0, search.content_ids(['some-slug-not-a-uuid']).count)
      assert_equal(0, search.not_content_ids(['some-slug-not-a-uuid']).count)
    end

    # ---------- Filter::Common::Graph ----------

    test 'graph existence and like filter variants build executable queries' do
      [:exists_graph_filter, :not_exists_graph_filter, :like_graph_filter, :not_like_graph_filter].each do |method|
        assert_kind_of(Integer, search.public_send(method, nil, 'linked', 'linked').count)
      end
    end

    # ---------- Filter::Common::External ----------

    test 'not_external_system covers the import, all and typed sync branches' do
      assert_respond_to(search.not_external_system(nil), :count) # blank guard
      assert_kind_of(Integer, search.not_external_system([UUID], 'import').count)
      assert_kind_of(Integer, search.not_external_system([UUID], 'all').count)
      assert_kind_of(Integer, search.not_external_system([UUID], 'export').count)
    end

    # ---------- Filter::Common::User (shared_with with data links) ----------

    test 'shared_with unions the things resolved from a user data link' do
      thing = DataCycleCore::Thing.new(id: UUID, template_name: DataCycleCore::ThingTemplate.first.template_name)
      data_link = Object.new
      data_link.define_singleton_method(:item) { thing }

      valid_scope = [data_link]
      permission_scope = Object.new
      permission_scope.define_singleton_method(:valid) { valid_scope }
      receiver_scope = Object.new
      receiver_scope.define_singleton_method(:where) { |*| permission_scope }

      DataCycleCore::DataLink.stub(:by_receiver, ->(*) { receiver_scope }) do
        assert_kind_of(Integer, search.shared_with([admin_id]).count)
      end
    end
  end
end
