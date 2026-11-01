# frozen_string_literal: true

module DataCycleCore
  module ApiRenderer
    class StatisticsRenderer
      include DataCycleCore::ApiService

      DEFAULT_GROUPS = ['hour', 'day', 'week', 'month', 'quarter', 'year'].freeze
      DEFAULT_AGGREGATE_FUNCTIONS = ['COUNT'].freeze
      ALLOWED_ATTRIBUTES = {
        'dct:created' => 'created_at',
        'dct:modified' => 'updated_at'
      }.freeze
      SCHEDULE_GROUPS = (DEFAULT_GROUPS - ['hour']).freeze
      SCHEDULE_MAX_RANGE = 2.years

      attr_reader :query, :attribute

      def initialize(query:, attribute: nil, time: nil, group_by: nil, data_format: nil)
        @from = time&.dig(:in, :min).presence&.then { |t| Time.zone.parse(t) }
        @to = time&.dig(:in, :max).presence&.then { |t| Time.zone.parse(t) }
        @data_format = data_format || 'array'
        @timezone = Time.zone.now.time_zone.name

        @attribute = ALLOWED_ATTRIBUTES[attribute]
        @schedule_relations = api_attribute_mapping(attribute, DataCycleCore::Content::Content::SCHEDULE_PROPERTY_TYPES) if @attribute.nil?

        if @attribute.nil? && @schedule_relations.blank?
          @error = "attribute '#{attribute}' not found!"
          return
        end

        @query = query.reorder(nil)

        group_by = "count_#{group_by}" if group_by&.in?(DEFAULT_GROUPS)

        if group_by.present? && !respond_to?(group_by)
          @error = "wrong groupBy parameter -> #{group_by}"
          return
        end

        @group_by = group_by.presence || 'default'
        @error = schedule_error if schedule_attribute?
      end

      def render(render_format)
        raise Error::RendererError, @error if @error.present?

        transform_data(render_format.to_s)
      end

      def group_and_filter_query
        unless schedule_attribute?
          @query = query.where(ActiveRecord::Base.send(:sanitize_sql_array, ["#{attribute} >= ?", @from])) if @from.present?
          @query = query.where(ActiveRecord::Base.send(:sanitize_sql_array, ["#{attribute} <= ?", @to])) if @to.present?
        end

        @query = send(@group_by)
      end

      def sql_for_data_format(combined_format)
        return send(:"#{combined_format}_#{@group_by}") if @group_by.present? && respond_to?(:"#{combined_format}_#{@group_by}")

        return send(combined_format) if respond_to?(combined_format)

        raise Error::RendererError, "Combination Format/dataFormat not allowed: #{combined_format}"
      end

      def transform_data(data_format)
        group_and_filter_query

        ActiveRecord::Base.connection.select_all(
          Arel.sql(
            sql_for_data_format("#{data_format}_#{@data_format}")
          )
        ).first&.values&.first
      end

      def csv_array
        <<~SQL.squish
          SELECT concat('timestamp; value', chr(10), string_agg(concat(to_json(ts.ts), '; ', ts.value::text), chr(10)))
          FROM (#{query.to_sql}) ts
        SQL
      end

      def json_array
        scale_sql = ", 'meta', JSON_BUILD_OBJECT('scaleX', '#{@scale_x}')" if @scale_x.present?

        <<~SQL.squish
          SELECT json_build_object('data', COALESCE(json_agg(json_build_array(ts.ts, ts.value)), '[]'::json)#{scale_sql})
          FROM (#{query.to_sql}) ts
        SQL
      end

      def json_object
        scale_sql = ", 'meta', JSON_BUILD_OBJECT('scaleX', '#{@scale_x}')" if @scale_x.present?

        <<~SQL.squish
          SELECT json_build_object('data', COALESCE(json_agg(json_build_object('x', ts.ts, 'y', ts.value)), '[]'::json)#{scale_sql})
          FROM (#{query.to_sql}) ts
        SQL
      end

      def default
        query
          .select("things.#{attribute} AS ts, things.id AS value")
          .reorder(attribute.to_sym => :asc)
      end

      def group_by_function(group, aggregate_function)
        @scale_x = group

        return schedule_day_counts(group) if schedule_attribute?

        query
          .select("DATE_TRUNC('#{group}', things.#{attribute}, '#{@timezone}') AS ts, #{aggregate_function}(things.id) AS value")
          .group(:ts)
          .reorder(ts: :asc)
      end

      DEFAULT_AGGREGATE_FUNCTIONS.each do |aggregate_function|
        DEFAULT_GROUPS.each do |group|
          define_method(:"#{aggregate_function.underscore}_#{group.underscore}") do
            group_by_function(group, aggregate_function)
          end
        end
      end

      private

      def schedule_attribute?
        @schedule_relations.present?
      end

      # Occurrences are only materialized inside DataCycleCore::Schedule.occurrences_range; a
      # request beyond it would come back as 200 with silently empty days.
      def schedule_error
        return "groupBy must be one of #{SCHEDULE_GROUPS.join(', ')} for schedule attributes" unless @group_by.delete_prefix('count_').in?(SCHEDULE_GROUPS)
        return 'time[in][min] and time[in][max] are required for schedule attributes' if @from.nil? || @to.nil?
        return "time range must not exceed #{SCHEDULE_MAX_RANGE.inspect}" if @to > @from + SCHEDULE_MAX_RANGE

        window = DataCycleCore::Schedule.occurrences_range
        return if @from.to_date >= window[:range_start] && @to.to_date <= window[:range_end]

        "time range must lie within #{window[:range_start]} and #{window[:range_end]}, the window occurrences are materialized for"
      end

      # Counts each thing once per calendar day one of its occurrences touches, then buckets the days.
      #
      # `occurrences` is a stored tstzmultirange with a GiST index, so `&&` prunes schedules outside
      # the requested range before they get expanded. The expansion runs over `timestamp`, not
      # `timestamptz`: a 1-day step over timestamptz crosses a DST change as 23 or 25 hours, which
      # would skip or double a calendar day. Ranges are half-open, so an all-day event 11.-13.9. ends
      # at 14.9. 00:00; the microsecond epsilon keeps the 14th out.
      #
      # The relations come from the property type, not from ApiService::API_SCHEDULE_ATTRIBUTES:
      # that list names the filter keys, so a schedule property a template declares under another
      # name would be missed, and its `schedule` entry has no relation of its own.
      def schedule_day_counts(group)
        from_date = @from.to_date
        to_date = @to.to_date

        days = ActiveRecord::Base.sanitize_sql_array([<<~SQL.squish, { timezone: @timezone, from: from_date, to: to_date }])
          CROSS JOIN LATERAL unnest(schedules.occurrences) AS occurrence(span)
          CROSS JOIN LATERAL generate_series(
            GREATEST((lower(occurrence.span) AT TIME ZONE :timezone)::date, :from::date)::timestamp,
            LEAST(((upper(occurrence.span) - INTERVAL '1 microsecond') AT TIME ZONE :timezone)::date, :to::date)::timestamp,
            INTERVAL '1 day'
          ) AS day
        SQL

        DataCycleCore::Schedule
          .where(thing_id: query.reselect(:id), relation: @schedule_relations)
          .where('schedules.occurrences && tstzrange(?, ?)', from_date.in_time_zone, (to_date + 1).in_time_zone)
          .joins(days)
          .select("DATE_TRUNC('#{group}', day)::date AS ts, COUNT(DISTINCT schedules.thing_id) AS value")
          .group(:ts)
          .order(ts: :asc)
      end
    end
  end
end

ActiveSupport.run_load_hooks :data_cycle_api_renderer_statistics_renderer, DataCycleCore::ApiRenderer::StatisticsRenderer
