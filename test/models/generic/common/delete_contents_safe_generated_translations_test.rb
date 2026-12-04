# frozen_string_literal: true

require 'test_helper'
require 'helpers/delete_contents_safe_test_helper'

module DataCycleCore
  # DeleteContentsSafe with the translations the GeneratedTranslation feature generated (#50280)
  class DeleteContentsSafeGeneratedTranslationsTest < DataCycleCore::TestCases::ActiveSupportTestCase
    include DataCycleCore::DeleteContentsSafeTestHelper

    # Stands in for the GeneratedTranslation feature, which core does not depend on: its reader takes
    # the flag from the stored translation.
    def with_generated_translations
      DataCycleCore::Thing.define_method(:generated_translation_locales) { translations.filter_map { |t| t.locale.to_sym if t.content&.dig('generated_translation') } }

      yield
    ensure
      DataCycleCore::Thing.remove_method(:generated_translation_locales)
    end

    # Marks a translation as the feature writes it; generated: false is one the editors took over.
    def mark_generated(content, locale, source: 'de', generated: true)
      translation = content.translations.in_locale(locale)
      translation.update_column(:content, (translation.content || {}).merge('generated_translation' => generated, 'generated_translation_source' => source))
    end

    test 'process_content destroys a content whose other translations were generated from the deleted one, with their embedded contents' do
      content = create_content('POI', { name: 'DCS Generated', external_key: 'dcs-generated', external_source_id: @local_system.id })
      # overlay is translated, so the generated locale has an embedded content of its own
      I18n.with_locale(:en) { update_content(content, { name: 'DCS Generated EN', overlay: [{ name: 'DCS Generated Overlay EN' }] }) }
      mark_generated(content, :en)
      embedded_ids = content.embedded_contents.pluck(:id)
      deleted = []

      kept = counted(:kept) do
        deleted = counted(:deleted) do
          with_generated_translations { @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-generated'), locale: :de, options: { import: { external_key_path: 'id' } }) }
        end
      end

      assert_nil(DataCycleCore::Thing.find_by(id: content.id))
      assert_not_empty(embedded_ids)
      assert_empty(DataCycleCore::Thing.where(id: embedded_ids))
      assert_equal([[1, 'POI'], 0], [[deleted.size, deleted.first[:template_name]], kept.size])
    end

    test 'process_content keeps every translation of a content it destroys in one deleted version' do
      content = create_content('POI', { name: 'DCS Restorable', external_key: 'dcs-restorable', external_source_id: @local_system.id })
      I18n.with_locale(:en) { update_content(content, { name: 'DCS Restorable EN' }) }
      mark_generated(content, :en)

      with_generated_translations { @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-restorable'), locale: :de, options: { import: { external_key_path: 'id' } }) }

      # dc:restore:contents:from_ids restores every deleted version
      assert_equal([[:de, :en]], DataCycleCore::Thing::History.where(thing_id: content.id).where.not(deleted_at: nil).map { |history| history.available_locales.sort })
    end

    test 'process_content destroys a content whose source translation an earlier run destroyed already' do
      content = I18n.with_locale(:en) { create_content('POI', { name: 'DCS Leftover', external_key: 'dcs-leftover', external_source_id: @local_system.id }) }
      mark_generated(content, :en)

      deleted = counted(:deleted) do
        with_generated_translations { @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-leftover'), locale: :de, options: { import: { external_key_path: 'id' } }) }
      end

      assert_nil(DataCycleCore::Thing.find_by(id: content.id))
      assert_equal(1, deleted.size)
    end

    test 'process_content destroys a translation generated from a generated one along with their source' do
      original_locales = I18n.available_locales
      I18n.available_locales = original_locales + [:fr]
      content = create_content('POI', { name: 'DCS Chain', external_key: 'dcs-chain', external_source_id: @local_system.id })
      I18n.with_locale(:en) { update_content(content, { name: 'DCS Chain EN' }) }
      I18n.with_locale(:fr) { update_content(content, { name: 'DCS Chain FR' }) }
      mark_generated(content, :en)
      mark_generated(content, :fr, source: 'en')

      with_generated_translations { @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-chain'), locale: :de, options: { import: { external_key_path: 'id' } }) }

      assert_nil(DataCycleCore::Thing.find_by(id: content.id))
    ensure
      I18n.available_locales = original_locales
    end

    test 'process_content destroys a content whose generated translations were generated from each other' do
      original_locales = I18n.available_locales
      I18n.available_locales = original_locales + [:nl]
      content = create_content('POI', { name: 'DCS Cycle', external_key: 'dcs-cycle', external_source_id: @local_system.id })
      I18n.with_locale(:en) { update_content(content, { name: 'DCS Cycle EN' }) }
      I18n.with_locale(:nl) { update_content(content, { name: 'DCS Cycle NL' }) }
      # the nightly run regenerated de from the en a source delete left behind
      mark_generated(content, :de, source: 'en')
      mark_generated(content, :en)
      mark_generated(content, :nl, source: 'en')

      with_generated_translations { @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-cycle'), locale: :de, options: { import: { external_key_path: 'id' } }) }

      assert_nil(DataCycleCore::Thing.find_by(id: content.id))
    ensure
      I18n.available_locales = original_locales
    end

    test 'process_content keeps a generated translation the editors took over and counts the content as kept' do
      content = create_content('POI', { name: 'DCS Taken Over', external_key: 'dcs-taken-over', external_source_id: @local_system.id })
      I18n.with_locale(:en) { update_content(content, { name: 'DCS Taken Over EN' }) }
      mark_generated(content, :en, generated: false)
      deleted = []

      kept = counted(:kept) do
        deleted = counted(:deleted) do
          with_generated_translations { @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-taken-over'), locale: :de, options: { import: { external_key_path: 'id' } }) }
        end
      end

      assert_equal([:en], content.reload.available_locales)
      assert_equal([1, 0], [kept.size, deleted.size])
    end

    test 'process_content keeps a generated translation the source still delivers' do
      content = create_content('POI', { name: 'DCS Delivered Generated', external_key: 'dcs-delivered-generated', external_source_id: @local_system.id })
      I18n.with_locale(:en) { update_content(content, { name: 'DCS Delivered Generated EN' }) }
      # an import that writes a generated locale keeps the flag
      mark_generated(content, :en)
      raw_data = [RawItem.new({ de: { 'id' => 'dcs-delivered-generated', 'deleted_at' => Time.zone.now }, en: { 'id' => 'dcs-delivered-generated' } })]

      with_generated_translations { @subject.process_content(utility_object: @utility_object, raw_data:, locale: :de, options: { import: { external_key_path: 'id' } }) }

      assert_equal([:en], content.reload.available_locales)
    end

    test 'process_content keeps an imported translation and a translation generated from it' do
      original_locales = I18n.available_locales
      I18n.available_locales = original_locales + [:fr]
      content = create_content('POI', { name: 'DCS Mixed', external_key: 'dcs-mixed', external_source_id: @local_system.id })
      I18n.with_locale(:fr) { update_content(content, { name: 'DCS Mixed FR' }) }
      I18n.with_locale(:en) { update_content(content, { name: 'DCS Mixed EN' }) }
      mark_generated(content, :en, source: 'fr')

      kept = counted(:kept) do
        with_generated_translations { @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-mixed'), locale: :de, options: { import: { external_key_path: 'id' } }) }
      end

      assert_equal([:en, :fr], content.reload.available_locales.sort)
      assert_equal(1, kept.size)
    ensure
      I18n.available_locales = original_locales
    end

    test 'process_content destroys only the translations generated from the deleted one' do
      original_locales = I18n.available_locales
      I18n.available_locales = original_locales + [:fr]
      content = create_content('POI', { name: 'DCS Partly', external_key: 'dcs-partly', external_source_id: @local_system.id })
      I18n.with_locale(:fr) { update_content(content, { name: 'DCS Partly FR' }) }
      I18n.with_locale(:en) { update_content(content, { name: 'DCS Partly EN' }) }
      mark_generated(content, :en)

      with_generated_translations { @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-partly'), locale: :de, options: { import: { external_key_path: 'id' } }) }

      assert_equal([:fr], content.reload.available_locales)
    ensure
      I18n.available_locales = original_locales
    end

    test 'process_content hands over a content whose other translations were generated, with all of them' do
      content = create_content('POI', { name: 'DCS Generated Handover', external_key: 'dcs-generated-handover', external_source_id: @local_system.id })
      I18n.with_locale(:en) { update_content(content, { name: 'DCS Generated Handover EN' }) }
      mark_generated(content, :en)
      DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'dcs-generated-handover-import', sync_type: 'import')

      with_generated_translations { @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-generated-handover'), locale: :de, options: { import: { external_key_path: 'id' } }) }

      assert_equal([@importing_system.id, 'dcs-generated-handover-import'], [content.reload.external_source_id, content.external_key])
      assert_equal([:de, :en], content.available_locales.sort)
    end

    test 'process_content destroys a content with generated translations and its import syncs when delete_all_duplicates is set' do
      content = create_content('POI', { name: 'DCS Generated Duplicates', external_key: 'dcs-generated-duplicates', external_source_id: @local_system.id })
      I18n.with_locale(:en) { update_content(content, { name: 'DCS Generated Duplicates EN' }) }
      mark_generated(content, :en)
      sync = DataCycleCore::ExternalSystemSync.create!(syncable: content, external_system: @importing_system, external_key: 'dcs-generated-duplicates-import', sync_type: 'import')

      with_generated_translations { @subject.process_content(utility_object: @utility_object, raw_data: raw_for('dcs-generated-duplicates'), locale: :de, options: { import: { external_key_path: 'id', delete_all_duplicates: true } }) }

      assert_nil(DataCycleCore::Thing.find_by(id: content.id))
      assert_not(DataCycleCore::ExternalSystemSync.exists?(sync.id))
    end
  end
end
