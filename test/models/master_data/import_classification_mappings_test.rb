# frozen_string_literal: true

require 'test_helper'
require 'tmpdir'

module DataCycleCore
  class ImportClassificationMappingsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @base_path = Rails.root.join('..', 'fixtures', 'classifications', 'base')
      @append_path = Rails.root.join('..', 'fixtures', 'classifications', 'append')
      @clear_path = Rails.root.join('..', 'fixtures', 'classifications', 'clear_mappings')

      @importer = DataCycleCore::MasterData::Concepts::ConceptImporter
    end

    test 'import base classifications and mappings' do
      importer = @importer.new(paths: [@base_path])
      importer.import
      concepts = DataCycleCore::Concept.includes(:concept_path).for_tree(['FirstTree', 'SecondTree']).to_h { |ca| [ca.full_path, { primary_id: ca.id, additional_ids: ca.mapped_concepts.pluck(:id) }] }

      assert_equal concepts.values_at('SecondTree > Tag 1').pluck(:primary_id).to_set, concepts.dig('FirstTree > Tag 1', :additional_ids).to_set
      assert_equal concepts.values_at('SecondTree > Tag 2', 'SecondTree > Tag 3').pluck(:primary_id).to_set, concepts.dig('FirstTree > Tag 2', :additional_ids).to_set
    end

    test 'import append classifications and mappings' do
      importer = @importer.new(paths: [@base_path, @append_path])
      importer.import
      concepts = DataCycleCore::Concept.includes(:concept_path).for_tree(['FirstTree', 'SecondTree']).to_h { |ca| [ca.full_path, { primary_id: ca.id, additional_ids: ca.mapped_concepts.pluck(:id) }] }

      assert_equal concepts.values_at('SecondTree > Tag 1').pluck(:primary_id).to_set, concepts.dig('FirstTree > Tag 1', :additional_ids).to_set
      assert_equal concepts.values_at('SecondTree > Tag 2', 'SecondTree > Tag 3').pluck(:primary_id).to_set, concepts.dig('FirstTree > Tag 2', :additional_ids).to_set
      assert_equal concepts.values_at('SecondTree > Tag 3 > Tag 3.1').pluck(:primary_id).to_set, concepts.dig('FirstTree > Tag 3', :additional_ids).to_set
    end

    test 'import clear classifications and mappings' do
      importer = @importer.new(paths: [@base_path, @clear_path])
      importer.import
      concepts = DataCycleCore::Concept.includes(:concept_path).for_tree(['FirstTree', 'SecondTree']).to_h { |ca| [ca.full_path, { primary_id: ca.id, additional_ids: ca.mapped_concepts.pluck(:id) }] }

      assert_equal [].to_set, concepts.dig('FirstTree > Tag 1', :additional_ids).to_set
      assert_equal [].to_set, concepts.dig('FirstTree > Tag 2', :additional_ids).to_set
      assert_equal [].to_set, concepts.dig('FirstTree > Tag 3', :additional_ids).to_set
    end

    test 'an unresolved path is a warning naming its file, and the resolved mappings still import' do
      Dir.mktmpdir do |dir|
        path = File.join(dir, 'classification_mappings.yml')
        File.write(path, { 'FirstTree' => { 'FirstTree > Tag 3' => ['SecondTree > Tag 3 > Tag 3.1', 'SecondTree > Missing'] } }.to_yaml)
        importer = @importer.new(paths: [@base_path, dir])
        importer.import

        assert_predicate importer, :valid?
        assert_equal ["unresolved path in #{path} => SecondTree > Missing"], importer.warnings
      end

      concepts = DataCycleCore::Concept.includes(:concept_path).for_tree(['FirstTree', 'SecondTree']).to_h { |ca| [ca.full_path, { primary_id: ca.id, additional_ids: ca.mapped_concepts.pluck(:id) }] }

      assert_equal concepts.values_at('SecondTree > Tag 3 > Tag 3.1').pluck(:primary_id).to_set, concepts.dig('FirstTree > Tag 3', :additional_ids).to_set
    end
  end
end
