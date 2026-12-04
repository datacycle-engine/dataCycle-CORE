# frozen_string_literal: true

module DataCycleCore
  module StoredFilterExtensions
    # A named stored filter is also the SQL function public.stored_filter_<id>(), which
    # resolve_stored_search() runs for Grafana dashboards. Its body is the filter's query as of its last
    # rebuild, with every concept and concept scheme id spelled out as a literal.
    module SqlRepresentation
      extend ActiveSupport::Concern

      included do
        after_destroy :drop_sql_representation!
        after_save :sync_sql_representation!, if: :sql_representation_update_needed?
      end

      class_methods do
        # Rebuilds the SQL function of every named stored filter whose body names +text+, through its own
        # filters or through a nested one, whose SQL filter_ids and union_filter_ids copy in
        # (Filter::Common::Union). Code that writes `parameters` in raw SQL skips the after_save, so it
        # calls this after the write: the rebuild reads the current parameters.
        #
        # A filter whose rebuild fails keeps its function, and the error goes to the error reporter: one
        # broken filter must not block the concept merge or destroy that changed its parameters, nor a
        # deploy whose migration rebuilds it.
        #
        # @param text [String] the id the write replaced or removed, or a column a migration dropped
        def sync_sql_representations_containing(text)
          function_names = connection.select_values(sanitize_sql([<<~SQL.squish, "%#{text}%"]))
            SELECT proname
            FROM pg_proc
            WHERE pronamespace = 'public'::regnamespace
              AND proname LIKE 'stored\\_filter\\_%'
              AND prosrc LIKE ?
          SQL
          ids = function_names.map { |name| name.delete_prefix('stored_filter_').tr('_', '-') }

          where(id: ids).find_each do |stored_filter|
            transaction(requires_new: true) { stored_filter.sync_sql_representation! }
          rescue StandardError => e
            Rails.error.report(e, handled: true, context: { stored_filter_id: stored_filter.id })
          end
        end
      end

      # Derive the database representation name used for SQL-resolved filters.
      #
      # Returns nil if the record has no id.
      def sql_representation_name
        return if id.blank?

        "stored_filter_#{id.to_s.tr('-', '_')}"
      end

      # Drop the persisted SQL representation for this stored filter, if it exists.
      def drop_sql_representation!
        return if sql_representation_name.blank?

        self.class.connection.execute("DROP FUNCTION IF EXISTS public.#{sql_representation_name}()")
      end

      # Create or replace the SQL representation of this stored filter.
      #
      # A SQL representation is only created for named stored filters.
      # If a stored filter is "deleted" by removing its name, the SQL representation is therefore dropped as well.
      def sync_sql_representation!
        return if sql_representation_name.blank?
        return drop_sql_representation! if name.blank?

        cached_before = cached_result
        # `except(:order)` strips the default ORDER BY: the representation is consumed as a
        # membership set, so any ordering is pure overhead (a wasted sort on every resolve).
        filter_sql = DataCycleCore::Filter::Common::ConceptArea.without_polygon_bounds do
          cached(false).apply(skip_ordering: true).except(:order).select(:id).to_sql
        end
        self.cached_result = cached_before

        # Use a randomized dollar-quote tag guaranteed not to occur in the body, so a filter
        # value containing a literal "$func$" cannot break out of the function definition (SQL injection).
        quote_tag = "dc_sql_repr_#{SecureRandom.hex(16)}"
        quote_tag = "dc_sql_repr_#{SecureRandom.hex(16)}" while filter_sql.include?("$#{quote_tag}$")

        self.class.connection.execute(<<~SQL.squish)
          CREATE OR REPLACE FUNCTION public.#{sql_representation_name}()
          RETURNS SETOF uuid
          LANGUAGE sql
          STABLE
          SET search_path = public
          AS $#{quote_tag}$
            #{filter_sql}
          $#{quote_tag}$;
        SQL
      end

      private

      def sql_representation_update_needed?
        saved_change_to_id? ||
          saved_change_to_name? ||
          saved_change_to_parameters? ||
          (respond_to?(:saved_change_to_sort_parameters?) && saved_change_to_sort_parameters?)
      end
    end
  end
end
