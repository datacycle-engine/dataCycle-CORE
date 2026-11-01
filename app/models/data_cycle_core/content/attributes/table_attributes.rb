# frozen_string_literal: true

module DataCycleCore
  module Content
    module Attributes
      # Defines typed table template attributes over the jsonb storage the value already lives in:
      # things.metadata for storage_location: value, the content of the current locale's translation
      # for translated_value.
      #
      # The setter writes the value into that storage, so the Thing's own save persists it, and the
      # getter always reads it from there through Content#get_property_value, per locale. The
      # attribute only mirrors the value for dirty tracking: it holds one value per instance, so
      # reading it would answer a translated table in the locale of the last assignment.
      module TableAttributes
        # Custom ActiveModel type that normalizes a table to rows of string cells.
        class TableType < VirtualAttributeType
          # Casts a table (an array of rows) to rows of strings, the form
          # DataConverter.convert_to_type('table') reads it back in. A row may be nil, as in a
          # stored table, so what the getter and table_data_was answer can be assigned back.
          #
          # @param value [Array<Array<Object>, nil>, nil] Table rows.
          # @return [Array<Array<String>, nil>, nil] Table rows with string cells.
          # @raise [ArgumentError] for a value that is no table.
          def cast(value)
            raise ArgumentError, "expected a table (an array of rows), got #{value.inspect}" unless value.nil? || (value.is_a?(::Array) && value.all? { |row| row.nil? || row.is_a?(::Array) })

            DataCycleCore::MasterData::DataConverter.convert_to_type('table', value)
          end
        end

        # Runs AR's restore of a table attribute in the locale its original value was read in.
        # restore_table_data! assigns that original through the setter, and the setter writes into
        # the current locale: a restore under :en would otherwise write the German original into
        # the English translation.
        module LocaleBoundRestore
          private

          def restore_attribute!(attr_name)
            locale = table_attribute_locales[attr_name.to_s]
            return super if locale.nil?

            I18n.with_locale(locale) { super }
          end

          def table_attribute_locales
            @table_attribute_locales ||= {}
          end
        end

        # Removes a cleared table's key from its jsonb column instead of storing {"table_data" => nil},
        # and sets a column that was nil before back to nil, so an assignment that is undone leaves
        # the storage as it was: things.metadata needs no UPDATE, and a locale without a translation
        # gets none (Mobility drops a new translation before the save only while all its values are nil).
        module ClearedTableStorage
          private

          def remove_table_from_storage(prop_name)
            column, record = properties_for(prop_name)['storage_location'] == 'translated_value' ? ['content', translations.in_locale(I18n.locale)] : ['metadata', self]
            remaining = send(column)&.except(prop_name.to_s)
            remaining = nil if remaining.blank? && record&.attribute_in_database(column).nil?

            send(:"#{column}=", remaining)
          end
        end

        # Dynamically defines typed table attributes for a template subclass. Read-only models
        # (histories) are not written through the data hash and get none: an attribute would also
        # give them a writer, and Content#method_missing already reads their tables.
        #
        # @param klass [Class] Target STI subclass.
        # @param template [DataCycleCore::ThingTemplate] Source template definition.
        # @return [void]
        def define_table_attributes_for(klass, template)
          return unless klass <= DataCycleCore::Content::DataHash

          property_names = template.table_property_names
          return if property_names.empty?

          klass.include(LocaleBoundRestore, ClearedTableStorage)
          property_names.each { |prop_name| define_table_attribute_for(klass, prop_name) }
        end

        private

        def define_table_attribute_for(klass, prop_name)
          klass.attribute prop_name, TableType.new

          klass.define_method(prop_name) do
            get_property_value(prop_name, properties_for(prop_name))
          end

          # Compares against a fresh read of the storage, not the memoized getter value: a caller
          # may have changed that very array and assigned it back. Drops only this locale's
          # memoized value afterwards - reload_memoized would also discard the datahash_changes of
          # a running set_data_hash (see TableAttributesTest, "set_data_hash writes tables through
          # the attribute and still reports the change").
          klass.define_method(:"#{prop_name}=") do |value|
            new_value = type_for_attribute(prop_name).cast(value)
            current_value = load_json_attribute(prop_name, properties_for(prop_name), false)
            return if current_value == new_value

            seed_original(prop_name) do
              table_attribute_locales[prop_name] = I18n.locale
              current_value
            end
            self[prop_name] = new_value

            if new_value.nil?
              remove_table_from_storage(prop_name)
            else
              save_values(prop_name, new_value, properties_for(prop_name))
            end
            forget_memoized_value(attibute_cache_key(prop_name))
          end
        end
      end
    end
  end
end
