# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

module DataCycleCore
  module Content
    module Attributes
      # [#45472] Table properties as typed attributes (Attributes::TableAttributes): assignment writes
      # the value into its storage in memory (things.metadata, or the content of the current locale's
      # translation), the Thing's save persists it, and the attribute mirrors it for dirty tracking.
      class TableAttributesTest < DataCycleCore::TestCases::ActiveSupportTestCase
        TABLE = [['A', 'B'], ['1', '2']].freeze
        OTHER_TABLE = [['C'], ['3']].freeze

        before(:all) do
          @value_content = DataCycleCore::TestPreparations.create_content(template_name: 'Table', data_hash: { name: 'Table Attributes' })
          @translated_content = DataCycleCore::TestPreparations.create_content(template_name: 'Entity-With-Collection-And-Table', data_hash: { name: 'Table Attributes Translated' })
        end

        def fresh(content)
          DataCycleCore::Thing.find(content.id)
        end

        def persisted_value(content)
          DataCycleCore::Thing.where(id: content.id).pick(:metadata)&.dig('table_data')
        end

        def persisted_translation(content, locale)
          DataCycleCore::Thing::Translation.where(thing_id: content.id, locale: locale.to_s).pick(:content)&.dig('table_data')
        end

        def save_table(content, table)
          content = fresh(content)
          content.table_data = table
          content.save!
          content
        end

        test 'assigning writes nothing to the database and the getter answers at once' do
          content = fresh(@value_content)

          assert_no_changes -> { persisted_value(content) } do
            content.table_data = TABLE
          end

          assert_equal TABLE, content.table_data
          assert_predicate content, :table_data_changed?
          assert_nil content.table_data_was
        end

        test 'save persists into metadata, reload reads it back' do
          content = save_table(@value_content, TABLE)

          assert_equal TABLE, persisted_value(content)
          assert_not_predicate content, :table_data_changed?
          assert_equal [nil, TABLE], content.saved_changes['table_data']
          assert_equal TABLE, content.reload.table_data
        end

        test 'cells are stored as strings, and the same table as numbers is no change' do
          content = save_table(@value_content, [['A'], [1]])

          assert_equal [['A'], ['1']], persisted_value(content)

          content = fresh(@value_content)
          content.table_data = [['A'], [1]]

          assert_not_predicate content, :table_data_changed?
        end

        test 'nil clears the table, and nil to [] is a change' do
          save_table(@value_content, TABLE)
          content = save_table(@value_content, nil)

          assert_nil persisted_value(content)

          content = fresh(@value_content)
          content.table_data = []

          assert_predicate content, :table_data_changed?
        end

        test 'update(table_data:) saves' do
          content = fresh(@value_content)
          content.update!(table_data: TABLE)

          assert_equal TABLE, persisted_value(content)
        end

        test 'restore_table_data! reverts the value and its storage' do
          save_table(@value_content, TABLE)
          content = fresh(@value_content)
          content.table_data = OTHER_TABLE
          content.restore_table_data!

          assert_not_predicate content, :table_data_changed?
          assert_equal TABLE, content.table_data

          content.save!

          assert_equal TABLE, persisted_value(content)
        end

        test 'a table read from the getter, changed and assigned back is saved' do
          save_table(@value_content, TABLE)
          content = fresh(@value_content)

          table = content.table_data
          table << ['3', '4']
          content.table_data = table

          assert_predicate content, :table_data_changed?

          content.save!

          assert_equal [*TABLE, ['3', '4']], persisted_value(content)
        end

        test 'a stored table with a nil row is restored and overwritten instead of failing' do
          content = fresh(@value_content)
          content.update_column(:metadata, (content.metadata || {}).merge('table_data' => [['A'], nil]))
          content = fresh(@value_content)

          content.table_data = TABLE
          content.restore_table_data!

          assert_equal [['A'], nil], content.table_data
          assert_not_predicate content, :changed?

          content.table_data = TABLE
          content.save!

          assert_equal TABLE, persisted_value(content)
        end

        test 'anything but an array of rows raises an ArgumentError' do
          assert_raises(ArgumentError) { fresh(@value_content).table_data = 'A,B' }
          assert_raises(ArgumentError) { fresh(@value_content).table_data = [['A'], 'B'] }
        end

        test 'a translated table is written to the translation of the current locale only' do
          content = fresh(@translated_content)
          content.table_data = TABLE

          I18n.with_locale(:en) { assert_nil content.table_data }

          content.save!

          assert_equal TABLE, persisted_translation(content, :de)
          assert_nil persisted_translation(content, :en)
        end

        test 'assigning in a locale without a translation creates it on save' do
          content = fresh(@translated_content)

          I18n.with_locale(:en) do
            content.table_data = OTHER_TABLE
            content.save!
          end

          assert_equal OTHER_TABLE, persisted_translation(content, :en)
        end

        test 'an assignment undone in a locale without a translation creates none' do
          content = fresh(@translated_content)

          I18n.with_locale(:en) do
            content.table_data = OTHER_TABLE
            content.restore_table_data!
          end
          content.save!

          assert_not DataCycleCore::Thing::Translation.exists?(thing_id: content.id, locale: 'en')

          I18n.with_locale(:en) do
            content.table_data = OTHER_TABLE
            content.table_data = nil
            content.save!
          end

          assert_not DataCycleCore::Thing::Translation.exists?(thing_id: content.id, locale: 'en')
        end

        test 'an assignment undone where no table was stored leaves the storage unchanged' do
          content = fresh(@value_content)
          content.update_column(:metadata, content.metadata&.except('table_data'))
          content = fresh(@value_content)

          content.table_data = TABLE
          content.restore_table_data!

          assert_not_predicate content, :changed?

          content = fresh(@translated_content)
          content.update_column(:name, 'Table Attributes Translated') if content.name.blank?
          content = fresh(@translated_content)
          translation = content.translations.in_locale(:de)

          content.table_data = TABLE
          content.restore_table_data!

          assert_not_predicate translation, :changed?
        end

        test 'the getter answers per locale while a change is pending' do
          content = save_table(@translated_content, TABLE)
          I18n.with_locale(:en) do
            content.table_data = OTHER_TABLE
            content.save!
          end

          content = fresh(@translated_content)
          content.table_data = [['X']]

          I18n.with_locale(:en) { assert_equal OTHER_TABLE, content.table_data }
          assert_equal [['X']], content.table_data
        end

        test 'restore under another locale restores the locale the table was assigned in' do
          save_table(@translated_content, TABLE)
          I18n.with_locale(:en) { save_table(@translated_content, OTHER_TABLE) }

          content = fresh(@translated_content)
          content.table_data = [['X']]
          I18n.with_locale(:en) { content.restore_table_data! }
          content.save!

          assert_equal TABLE, persisted_translation(content, :de)
          assert_equal OTHER_TABLE, persisted_translation(content, :en)
        end

        # set_data_hash sets datahash_changes before it assigns the properties, and its webhooks
        # and subscriber mails read them back after the save as previous_datahash_changes; the
        # setter must not discard them (reload_memoized would)
        test 'set_data_hash writes tables through the attribute and still reports the change' do
          content = fresh(@value_content)

          assert content.set_data_hash(data_hash: { table_data: [['A'], [1]] }, prevent_history: true, update_search_all: false)
          assert_equal [['A'], ['1']], persisted_value(content)
          assert_includes content.previous_datahash_changes.keys, 'table_data'
        end

        test 'set_data_hash reports no change for the stored table given as numbers' do
          save_table(@value_content, [['A'], ['1']])
          content = fresh(@value_content)

          assert content.set_data_hash(data_hash: { table_data: [['A'], [1]] }, prevent_history: true, update_search_all: false)
          assert_not_includes content.previous_datahash_changes.to_h.keys, 'table_data'
        end

        # see Differs::Table#diff; the Table template has no computed property, so the stub lends it one
        test 'set_data_hash answers input that is no table with a validation error where computed properties diff it first' do
          content = fresh(@value_content)

          content.stub(:computed_property_names, ['name']) do
            assert_not content.set_data_hash(data_hash: { table_data: 'A,B' }, prevent_history: true, update_search_all: false)
          end
          assert_predicate content.errors[:table_data], :present?
        end

        # set_data_hash snapshots the previous state into a history right before it writes,
        # so the newest history holds the table of the first call
        test 'histories expose the getter backed by their own metadata' do
          content = fresh(@value_content)
          content.set_data_hash(data_hash: { table_data: TABLE }, update_search_all: false)
          content.set_data_hash(data_hash: { table_data: OTHER_TABLE }, update_search_all: false)

          assert_equal TABLE, content.histories.first.table_data
        end
      end
    end
  end
end
