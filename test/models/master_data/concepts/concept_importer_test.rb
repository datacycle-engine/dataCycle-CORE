# frozen_string_literal: true

require 'test_helper'
require 'tmpdir'

module DataCycleCore
  # Unit coverage for the ConceptImporter parsing/merging helpers and the error
  # capture paths. The importer is built with both import flags disabled so the
  # constructor performs no IO, letting the pure transformation helpers be driven
  # directly; the DB-touching insert rescues are exercised through stubs.
  class ConceptImporterTest < DataCycleCore::TestCases::ActiveSupportTestCase
    def build
      DataCycleCore::MasterData::Concepts::ConceptImporter.new(import_concepts: false, import_mappings: false)
    end

    # --- render_errors ----------------------------------------------------------------

    test 'render_errors is a no-op without errors and prints the collected errors otherwise' do
      importer = build

      assert_nil importer.render_errors

      importer.instance_variable_set(:@errors, ['something broke'])

      assert_output(/errors were encountered during import/) { importer.render_errors }
    end

    test 'render_warnings is a no-op without warnings and prints the collected warnings otherwise' do
      importer = build

      assert_nil importer.render_warnings

      importer.instance_variable_set(:@warnings, ['something unresolved'])

      assert_output(/warnings were encountered during import/) { importer.render_warnings }
    end

    # --- append_concept_mappings! -----------------------------------------------------

    test 'append_concept_mappings! concatenates array and string values across files' do
      importer = build
      importer.send(:append_concept_mappings!, { 'a' => ['x'], 'b' => 'one' })
      importer.send(:append_concept_mappings!, { 'a' => ['y'], 'b' => 'two' })
      mappings = importer.instance_variable_get(:@concept_mappings)

      assert_equal ['x', 'y'], mappings['a']
      assert_equal ['one', 'two'], mappings['b']
    end

    # --- YAML loading error capture ---------------------------------------------------

    test 'load_*_from_path capture and record YAML parse errors per file' do
      importer = build

      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'classifications.yml'), "- [unterminated\n")
        File.write(File.join(dir, 'classification_mappings.yml'), "a: [unterminated\n")

        importer.send(:load_concepts_from_path, dir)
        importer.send(:load_concept_mappings_from_path, dir)
      end

      assert(importer.errors.any? { |e| e.include?('error loading YML File') })
      assert(importer.errors.any? { |e| e.include?('error loading mappings YML File') })
    end

    test 'a classification_mappings.yml without group labels is an error naming the file and the key' do
      Dir.mktmpdir do |dir|
        path = File.join(dir, 'classification_mappings.yml')
        File.write(path, { 'Tags > A' => 'Other > B', 'Tags > C' => ['Other > D'] }.to_yaml)
        importer = DataCycleCore::MasterData::Concepts::ConceptImporter.new(paths: [dir], import_concepts: false)

        assert_equal ["error loading mappings YML File (#{path}) => 'Tags > A' is no group label: nest the mappings under one"], importer.errors
      end
    end

    test 'a group label set to nil drops that group and keeps the others' do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'classification_mappings.yml'), { 'Cleared' => nil, 'Kept' => { 'Tags > A' => 'Other > B' } }.to_yaml)
        importer = DataCycleCore::MasterData::Concepts::ConceptImporter.new(paths: [dir], import_concepts: false)

        assert_empty importer.errors
        assert_equal({ 'Tags > A' => 'Other > B' }, importer.concept_mappings)
      end
    end

    # --- append_concept_schemes! (merge + deduplicate) --------------------------------

    test 'append_concept_schemes! merges and deduplicates Inhaltstypen across files' do
      importer = build
      importer.send(:append_concept_schemes!, [{ 'Inhaltstypen' => ['Artikel', 'Bild'] }])
      importer.send(:append_concept_schemes!, [{ 'Inhaltstypen' => ['Bild', 'Video'] }])
      concepts = importer.instance_variable_get(:@concept_schemes)['Inhaltstypen'][:concepts]

      assert_equal ['Artikel', 'Bild', 'Video'], concepts.pluck(:name)
    end

    # --- parse_concept_scheme (modern hash form) --------------------------------------

    test 'parse_concept_scheme parses a modern hash scheme with nested, i18n and described concepts' do
      importer = build
      scheme = importer.send(:parse_concept_scheme, {
        'name' => 'Tags',
        'external_key' => 'tags-key',
        'concepts' => [
          { 'name' => 'Plain', 'concepts' => [{ 'name' => 'Child' }] },
          { 'name' => { 'de' => 'Deutsch', 'en' => 'English' } },
          { 'name' => 'WithDesc', 'description' => { 'de' => 'eine Beschreibung' } }
        ]
      })

      assert_equal 'Tags', scheme[:name]
      assert_equal 'tags-key', scheme[:external_key]

      concepts = scheme[:concepts]

      assert_equal 'Tags > Plain', concepts.find { |c| c[:name] == 'Plain' }[:external_key]
      assert(concepts.any? { |c| c[:external_key] == 'Tags > Plain > Child' }) # nested recursion

      i18n = concepts.find { |c| c[:name_i18n].present? }

      assert_equal({ de: 'Deutsch', en: 'English' }, i18n[:name_i18n])
      assert_equal 'Tags > Deutsch', i18n[:external_key] # external key derived from the first available locale

      described = concepts.find { |c| c[:description_i18n].present? }

      assert_equal({ de: 'eine Beschreibung' }, described[:description_i18n])
    end

    test 'parse_concept_scheme reads a tree description given as a string or per locale' do
      importer = build
      plain = importer.send(:parse_concept_scheme, { 'name' => 'A', 'description' => 'Eine Beschreibung' })
      per_locale = importer.send(:parse_concept_scheme, { 'name' => 'B', 'description' => { 'de' => 'Deutsch', 'en' => '' } })
      undescribed = importer.send(:parse_concept_scheme, { 'name' => 'C' })

      assert_equal({ I18n.locale => 'Eine Beschreibung' }, plain[:description_i18n])
      assert_equal({ de: 'Deutsch' }, per_locale[:description_i18n])
      assert_not undescribed.key?(:description_i18n)
    end

    # #52307: like a concept's translations, a tree's description from the YAML only fills what is empty.
    test 'import describes a new tree and adds only the locales an existing tree lacks' do
      existing = DataCycleCore::ConceptScheme.create!(name: 'Importer Described', external_key: 'importer-described', description_i18n: { 'de' => 'Gepflegt' })

      Dir.mktmpdir do |dir|
        File.write(File.join(dir, 'classifications.yml'), [
          { 'name' => 'Importer Described', 'external_key' => 'importer-described', 'description' => { 'de' => 'Aus der YAML', 'en' => 'From the YAML' } },
          { 'name' => 'Importer New', 'description' => 'Neu' }
        ].to_yaml)

        importer = DataCycleCore::MasterData::Concepts::ConceptImporter.new(paths: dir, import_mappings: false)
        importer.import

        assert_empty importer.errors
      end

      assert_equal({ 'de' => 'Gepflegt', 'en' => 'From the YAML' }, existing.reload.description_i18n)
      assert_equal({ I18n.locale.to_s => 'Neu' }, DataCycleCore::ConceptScheme.find_by(name: 'Importer New').description_i18n)
    end

    # --- parse_concept_scheme (legacy form) -------------------------------------------

    test 'parse_concept_scheme parses a legacy scheme including the $$ internal prefix' do
      importer = build
      scheme = importer.send(:parse_concept_scheme, { '$$Hidden | public, internal' => ['ConceptA'] })

      assert_equal 'Hidden', scheme[:name]
      assert scheme[:internal]
      assert_equal ['public', 'internal'], scheme[:visibility]
      assert_equal 'Hidden', scheme[:external_key]
    end

    # --- insert rescues (DB stubbed to fail) ------------------------------------------

    test 'insert_concept_schemes records an error when the insert fails' do
      importer = build
      importer.instance_variable_set(:@concept_schemes, { 'X' => { name: 'X', external_key: 'x' } })

      DataCycleCore::ConceptScheme.stub(:where, ->(*_a, **_k) { raise 'db unavailable' }) do
        importer.send(:insert_concept_schemes)
      end

      assert(importer.errors.any? { |e| e.include?('error inserting concept_schemes') })
    end

    # The double has to answer `external_system_id` and `id`, the two members insert_concepts reads
    # off the scheme. Answering the former `external_source_id` instead left the scheme rejected
    # before the insert and the test green on a NoMethodError, which is why the assertion below
    # names the raised message rather than only the per-scheme prefix.
    test 'insert_concepts records a per-scheme error when the classification insert fails' do
      importer = build
      importer.instance_variable_set(:@concept_schemes, {
        'X' => { name: 'X', external_system_id: 7, concepts: [{ external_key: 'k', name: 'K' }] }
      })

      fake_scheme = Object.new
      fake_scheme.define_singleton_method(:blank?) { false }
      fake_scheme.define_singleton_method(:external_system_id) { 7 }
      fake_scheme.define_singleton_method(:id) { SecureRandom.uuid }
      fake_scheme.define_singleton_method(:insert_all_external_concepts) { |_concepts| raise 'insert failed' }

      relation = Object.new
      relation.define_singleton_method(:index_by) { |&_block| { 'X' => fake_scheme } }

      DataCycleCore::ConceptScheme.stub(:where, ->(*_a, **_k) { relation }) do
        importer.send(:insert_concepts)
      end

      assert(importer.errors.any? { |e| e.include?('error inserting concepts for X') && e.include?('insert failed') })
    end
  end
end
