# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  class ConceptSchemeTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @es_id = ExternalSystem.first.id
      @ctl = ConceptScheme.create(name: SecureRandom.hex(10), external_system_id: @es_id)
    end

    test 'destroy removes the scheme' do
      @ctl.destroy

      assert_raise(ActiveRecord::RecordNotFound) do
        ConceptScheme.find(@ctl.id)
      end
    end

    test 'create new concept_scheme' do
      concept_scheme1 = ConceptScheme.create(name: 'test', external_system_id: @es_id, internal: true, visibility: ['show'])

      assert concept_scheme1.is_a?(ConceptScheme)
      assert_equal 'test', concept_scheme1.name
      assert_equal @es_id, concept_scheme1.external_system_id
      assert concept_scheme1.internal
      assert_equal ['show'], concept_scheme1.visibility
      assert_equal ['trigger_webhooks'], concept_scheme1.change_behaviour
    end

    test 'create! new concept_scheme' do
      concept_scheme1 = ConceptScheme.create!(name: 'test', external_system_id: @es_id, internal: true, visibility: ['show'])

      assert concept_scheme1.is_a?(ConceptScheme)
      assert_equal 'test', concept_scheme1.name
      assert_equal @es_id, concept_scheme1.external_system_id
      assert concept_scheme1.internal
      assert_equal ['show'], concept_scheme1.visibility
      assert_equal ['trigger_webhooks'], concept_scheme1.change_behaviour
    end

    test 'visibility and the api / sync / select serializers' do
      scheme = ConceptScheme.create(name: 'cov', external_system_id: @es_id, internal: true, visibility: ['show'])

      assert_equal :de, scheme.first_available_locale
      assert scheme.visible?('show')
      assert_not scheme.visible?('edit')
      assert_equal scheme.id, scheme.to_api_default_values['@id']
      assert_equal 'DataCycleCore::ConceptScheme', scheme.to_hash['class_type']
      assert_kind_of DataCycleCore::Filter::SelectOption, scheme.to_select_option
      assert_kind_of Hash, scheme.to_sync_data
      assert_kind_of ActiveRecord::Relation, scheme.stored_filters
    end

    test 'create and create! accept an array of attribute hashes' do
      assert_equal [], ConceptScheme.create([])
      assert_equal [], ConceptScheme.create!([])
    end

    test 'class-level select options and sync data map over all schemes' do
      assert_kind_of Array, ConceptScheme.to_select_options
      assert_kind_of Array, ConceptScheme.to_sync_data
    end

    # Redmine #52971: the dC-Sync creates schemes this way, and a keyless one got a copy per import run
    test 'a scheme of an external system gets its name as key unless it names one' do
      synced = ConceptScheme.find_or_create_by('name' => 'CST Synced', 'external_system_id' => @es_id)

      assert_equal 'CST Synced', synced.external_key
      assert_equal 'given', ConceptScheme.create!(name: 'CST Given', external_system_id: @es_id, external_key: 'given').external_key
      assert_nil ConceptScheme.create!(name: 'CST Without System').external_key
    end

    test 'a scheme of an external system fails to create when its name is taken as key' do
      ConceptScheme.create!(name: 'CST Renamed', external_system_id: @es_id, external_key: 'CST Taken')
      scheme = ConceptScheme.create(name: 'CST Taken', external_system_id: @es_id)

      assert_not scheme.persisted?
      assert scheme.errors.added?(:external_key, :blank)
    end

    test 'the description is translated, and a deleted scheme keeps it' do
      scheme = ConceptScheme.new(name: 'Described Scheme')
      I18n.with_locale(:de) { scheme.description = 'Beschreibung' }
      I18n.with_locale(:en) { scheme.description = 'Description' }
      scheme.save!

      assert_equal [:de, :en], scheme.translated_locales.sort
      assert_equal 'Description', scheme.description(locale: :en)

      scheme.destroy

      assert_equal 'Beschreibung', ConceptScheme::History.find(scheme.id).description(locale: :de)
    end
  end
end
