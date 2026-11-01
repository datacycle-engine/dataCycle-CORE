# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # #52307: a tree's description, maintained per locale in the tree form of the classification admin.
  class ConceptSchemeDescriptionTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    setup do
      sign_in(DataCycleCore::User.find_by(email: 'tester@datacycle.at')) # role: admin (rank 10)
    end

    test 'a new tree takes its description in every submitted locale' do
      post classifications_path(format: :json), params: {
        concept_scheme: { name: 'Described Tree', translation: { de: { description: 'Deutsch' }, en: { description: 'English' } } }
      }

      assert_response :success
      assert_equal({ 'de' => 'Deutsch', 'en' => 'English' }, DataCycleCore::ConceptScheme.find_by(name: 'Described Tree').description_i18n)
    end

    test 'a changed locale leaves the other, and a blank one is removed' do
      scheme = DataCycleCore::ConceptScheme.create!(name: 'Described Tree', description_i18n: { 'de' => 'Deutsch', 'en' => 'English' })

      patch classifications_path(format: :json), params: { concept_scheme: { id: scheme.id, translation: { de: { description: "Neu\nzweizeilig" } } } }

      assert_response :success
      assert_equal({ 'de' => 'Neu zweizeilig', 'en' => 'English' }, scheme.reload.description_i18n)

      patch classifications_path(format: :json), params: { concept_scheme: { id: scheme.id, translation: { en: { description: '' } } } }

      assert_response :success
      assert_equal({ 'de' => 'Neu zweizeilig' }, scheme.reload.description_i18n)
    end

    # No import writes a description, so maintaining it takes :edit, which an admin holds on imported
    # trees as well, rather than the :update their name needs.
    test 'an admin describes an imported tree' do
      imported = DataCycleCore::ConceptScheme.create!(name: 'Imported Tree', external_system: DataCycleCore::ExternalSystem.first)

      patch classifications_path(format: :json), params: { concept_scheme: { id: imported.id, translation: { de: { description: 'Importiert' } } } }

      assert_response :success
      assert_equal 'Importiert', imported.reload.description(locale: :de)
    end
  end
end
