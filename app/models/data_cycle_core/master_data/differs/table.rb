# frozen_string_literal: true

module DataCycleCore
  module MasterData
    module Differs
      class Table < Basic
        # Compares both tables in the form they are stored in, rows of string cells: [['a'], [1]]
        # is saved as [['a'], ['1']], so it is no change against that stored table. Input that is no
        # table is compared as given: for a template with computed properties, check_update_computed
        # diffs the data hash before set_data_hash validates it, and the validation reports that input.
        #
        # @param a [Array<Array<Object>>, nil] Stored table.
        # @param b [Array<Array<Object>>, nil] Incoming table.
        # @return [Array, nil] The diff, or nil when both tables store the same.
        def diff(a, b, _template, _partial_update)
          return @diff_hash = basic_diff(a, b) unless [a, b].all? { |table| DataCycleCore::MasterData::Validators::Table.valid_table_data?(table) }

          table_a = DataCycleCore::MasterData::DataConverter.convert_to_type('table', a)
          table_b = DataCycleCore::MasterData::DataConverter.convert_to_type('table', b)
          @diff_hash = basic_diff(table_a, table_b)
        end
      end
    end
  end
end
