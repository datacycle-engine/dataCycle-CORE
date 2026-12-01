# frozen_string_literal: true

# [#47886] The embedding duplicate rule of datacycle-feature-embedding compares any content type now,
# so BildEmbedding became EmbeddingDistance. The method a pair records is the rule's identifier, so
# its pairs and every stored search filtering by it move to the new name; a pair an editor marked
# as no duplicate stays marked. Under its new name the rule scores at most MAX_INEXACT_SCORE, so a
# pair BildEmbedding scored 100 - the same picture - drops to it, and a saved search asking it for
# 100 finds none of its pairs, which the run names. Does nothing in a project that never configured
# the rule.
class RenameBildEmbeddingDuplicateMethod < ActiveRecord::Migration[8.1]
  OLD_METHOD = 'bild_embedding'
  NEW_METHOD = 'embedding_distance'

  def up
    return say('no thing_duplicates, nothing to rename') unless table_exists?(:thing_duplicates)

    merge_pairs_found_under_both_names
    renamed = DataCycleCore::ThingDuplicate
      .where(method: OLD_METHOD)
      .update_all(['method = ?, score = LEAST(score, ?)', NEW_METHOD, DataCycleCore::Utility::DuplicateCandidate::Base::MAX_INEXACT_SCORE])
    say "renamed #{renamed} duplicate pair(s) from #{OLD_METHOD} to #{NEW_METHOD}"

    filters = DataCycleCore::StoredFilter.where('collections.parameters::text LIKE ?', "%\"#{OLD_METHOD}\"%").to_a
    filters.each { |filter| filter.update_column(:parameters, renamed_method(filter.parameters)) }
    say "renamed the duplicate method in #{filters.size} stored filter(s)"
    name_unreachable_minimums(filters)

    resync_sql_representations
  end

  def down
  end

  private

  # unique_thing_duplicate_idx holds a pair once per method, so a pair a check on the new code
  # wrote again before this ran keeps the new row; it takes over the old row's false-alarm mark.
  def merge_pairs_found_under_both_names
    execute <<~SQL.squish
      UPDATE thing_duplicates AS renamed SET false_positive = renamed.false_positive OR old.false_positive
      FROM thing_duplicates AS old
      WHERE old.thing_ids = renamed.thing_ids AND old.method = '#{OLD_METHOD}' AND renamed.method = '#{NEW_METHOD}';

      DELETE FROM thing_duplicates AS old
      USING thing_duplicates AS renamed
      WHERE old.thing_ids = renamed.thing_ids AND old.method = '#{OLD_METHOD}' AND renamed.method = '#{NEW_METHOD}';
    SQL
  end

  # A named stored filter is a SQL function as well (StoredFilter#sync_sql_representation!), with the
  # method spelled into its body - and into the body of every named filter that nests it. The
  # update_column above leaves those selecting the old name, so every function that still does is
  # rebuilt from the renamed parameters.
  def resync_sql_representations
    names = select_values(sanitize_sql(["SELECT proname FROM pg_proc WHERE proname LIKE 'stored\\_filter\\_%' AND prosrc LIKE ?", "%'#{OLD_METHOD}'%"]))
    ids = names.map { |name| name.delete_prefix('stored_filter_').tr('_', '-') }
    filters = DataCycleCore::StoredFilter.where(id: ids).where.not(name: nil)

    say_with_time "rebuilding #{filters.count} SQL representation(s)" do
      filters.find_each(&:sync_sql_representation!)
    end
  end

  # @param value [Object] stored filter parameters, any depth
  # @return [Object] the same, with OLD_METHOD renamed wherever a 'method' names it - alone, or in
  #   the list the dashboard's multi-select saves
  def renamed_method(value)
    case value
    when Array then value.map { |item| renamed_method(item) }
    when Hash then value.to_h { |key, item| [key, key.to_s == 'method' ? renamed_value(item) : renamed_method(item)] }
    else value
    end
  end

  def renamed_value(method)
    return method.map { |item| item == OLD_METHOD ? NEW_METHOD : item } if method.is_a?(Array)

    method == OLD_METHOD ? NEW_METHOD : method
  end

  # @param filters [Array<DataCycleCore::StoredFilter>] the renamed ones
  def name_unreachable_minimums(filters)
    unreachable = filters.select { |filter| unreachable_minimum?(filter.parameters) }
    return if unreachable.empty?

    say "#{unreachable.size} renamed stored filter(s) ask #{NEW_METHOD} for a score above #{DataCycleCore::Utility::DuplicateCandidate::Base::MAX_INEXACT_SCORE}, which no pair of it reaches:"
    unreachable.each { |filter| say("#{filter.id} #{filter.name.inspect}", true) }
  end

  # @param value [Object] stored filter parameters, any depth
  # @return [Boolean] whether a filter value names NEW_METHOD with a minimum score above
  #   MAX_INEXACT_SCORE
  def unreachable_minimum?(value)
    case value
    when Array then value.any? { |item| unreachable_minimum?(item) }
    when Hash
      names = Array.wrap(value['method'] || value[:method])
      minimum = Float(value['min'] || value[:min], exception: false)
      return true if names.include?(NEW_METHOD) && minimum.to_f > DataCycleCore::Utility::DuplicateCandidate::Base::MAX_INEXACT_SCORE

      value.values.any? { |item| unreachable_minimum?(item) }
    else false
    end
  end

  def sanitize_sql(sql_and_binds)
    ActiveRecord::Base.sanitize_sql_array(sql_and_binds)
  end
end
