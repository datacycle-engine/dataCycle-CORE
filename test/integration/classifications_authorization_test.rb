# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # ClassificationsController#create, #update and #download check what the classification admin's
  # buttons and forms check. Their routes ask for nothing but the login, so without these checks any
  # signed-in user could create and rename trees and concepts or download a tree with its contents.
  # ClassificationsControllerTest covers create and update for the roles without classification rights.
  class ClassificationsAuthorizationTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
    setup do
      @concept_scheme = DataCycleCore::ConceptScheme.find_by(name: 'Tags')
      @admin = DataCycleCore::User.find_by(email: 'tester@datacycle.at') # role: admin (rank 10)
      @external_system = DataCycleCore::ExternalSystem.first
    end

    test 'a standard user cannot download a tree' do
      sign_in(build_throwaway_user(role_id: DataCycleCore::Role.find_by!(name: 'standard').id))

      get download_classifications_path(format: :csv), params: { concept_scheme_id: @concept_scheme.id, include_contents: 'true' }

      assert_response :unauthorized
    end

    # The form disables the name without :update, which an admin holds on own trees only.
    test 'an admin edits an imported tree but cannot rename it' do
      imported = DataCycleCore::ConceptScheme.create!(name: 'Auth Imported Tree', external_system: @external_system, visibility: ['classification_administration'])

      assert @admin.ability.can?(:edit, imported)
      assert_not @admin.ability.can?(:update, imported)

      sign_in(@admin)
      patch classifications_path(format: :json), params: {
        concept_scheme: { id: imported.id, name: 'Auth Imported Renamed', visibility: ['classification_administration', 'api'] }
      }

      assert_response :success
      imported.reload

      assert_equal 'Auth Imported Tree', imported.name
      assert_includes imported.visibility, 'api'
    end

    # :map_classifications alone opens the concept form and, like :edit on a tree, lets an admin
    # describe the concept, but not rename it.
    test 'an admin maps and describes an imported concept but cannot rename it' do
      imported = build_concept(@concept_scheme, 'Auth Imported Concept')
      imported.update!(external_system: @external_system, external_key: 'AUTH-IMPORTED-CONCEPT')
      target = build_concept(@concept_scheme, 'Auth Mapping Target')

      assert @admin.ability.can?(:map_classifications, imported)
      assert_not @admin.ability.can?(:update, imported)

      sign_in(@admin)

      assert_enqueued_with(job: DataCycleCore::ClassificationMappingJob) do
        patch classifications_path(format: :json), params: {
          concept: { id: imported.id, translation: { de: { name: 'Auth Imported Renamed', description: 'Auth Imported Description' } }, mapped_concept_ids: [target.id] }
        }
      end

      assert_response :success
      imported.reload

      assert_equal 'Auth Imported Concept', imported.name(locale: :de)
      assert_equal 'Auth Imported Description', imported.description(locale: :de)
    end

    # Internal concepts are left to system_admin: no role below may update or map one.
    test 'an admin cannot change an internal concept' do
      internal = build_concept(@concept_scheme, 'Auth Internal Concept')
      internal.update!(internal: true, ui_configs: { 'color' => '#aabbcc' })

      assert_not @admin.ability.can?(:update, internal)
      assert_not @admin.ability.can?(:map_classifications, internal)

      sign_in(@admin)
      patch classifications_path(format: :json), params: {
        concept: { id: internal.id, ui_configs: { color: '#ff0000' }, description: 'Auth Internal Description' }
      }

      assert_response :unauthorized
      internal.reload

      assert_equal '#aabbcc', internal.color
      assert_nil internal.description
    end

    # Rails permits name(1) along with name, and Active Record assigns it to name, so a gate comparing
    # keys alone would let a hand-built request rename imported records and set flags no admin may set.
    test 'an admin passes no gate with multiparameter keys' do
      imported_tree = DataCycleCore::ConceptScheme.create!(name: 'Auth Imported Tree', external_system: @external_system, visibility: ['classification_administration'], mappable: false)
      imported_concept = build_concept(@concept_scheme, 'Auth Imported Concept')
      imported_concept.update!(external_system: @external_system, external_key: 'AUTH-IMPORTED-CONCEPT', uri: 'https://example.com/imported', assignable: false)

      sign_in(@admin)
      patch classifications_path(format: :json), params: {
        concept_scheme: { id: imported_tree.id, 'name(1)' => 'Auth Forged', 'internal(1)' => '1', 'mappable(1)' => '1', 'hidden_mappings(1)' => '1' }
      }
      patch classifications_path(format: :json), params: {
        concept: { id: imported_concept.id, 'name(1)' => 'Auth Forged', 'uri(1)' => 'https://example.com/forged', 'assignable(1)' => '1', 'internal(1)' => '1', translation: { en: { 'name(1)' => 'Auth Forged' } } }
      }
      post classifications_path(format: :json), params: { concept_scheme: { name: 'Auth Created Tree', 'internal(1)' => '1' } }

      imported_tree.reload
      imported_concept.reload

      assert_equal 'Auth Imported Tree', imported_tree.name
      assert_not imported_tree.internal
      assert_not imported_tree.mappable
      assert_not imported_tree.hidden_mappings
      assert_equal ['Auth Imported Concept', 'Auth Imported Concept'], [imported_concept.name(locale: :de), imported_concept.name(locale: :en)]
      assert_equal 'https://example.com/imported', imported_concept.uri
      assert_not imported_concept.assignable
      assert_not imported_concept.internal
      assert_not DataCycleCore::ConceptScheme.find_by(name: 'Auth Created Tree').internal
    end

    # The concept form maps a persisted concept only, and only update checks the tree's mappable flag.
    test 'a new concept takes no mappings' do
      target = build_concept(@concept_scheme, 'Auth Mapping Target')
      sign_in(@admin)

      post classifications_path(format: :json), params: {
        concept_scheme_id: @concept_scheme.id,
        concept: { translation: { de: { name: 'Auth Created Concept' } }, mapped_concept_ids: [target.id] }
      }

      assert_response :success
      assert_empty DataCycleCore::Concept.find_by(internal_name: 'Auth Created Concept').mapped_concept_ids
    end

    # Every gate passes here, since the gates check the Concept class and a rule on the concepts of another
    # tree satisfies that: only the check on the new concept refuses a user without :create on concepts.
    test 'creating a concept needs :create on the concept as well as on its tree' do
      other_tree = DataCycleCore::ConceptScheme.create!(name: 'Auth Other Tree')
      ability = Class.new { include CanCan::Ability }.new.tap do |a|
        a.can(:create, DataCycleCore::ConceptScheme)
        a.can(:update, DataCycleCore::Concept, concept_scheme_id: other_tree.id)
      end
      sign_in(@admin)

      DataCycleCore::Ability.stub(:new, ability) do
        post classifications_path(format: :json), params: {
          concept_scheme_id: @concept_scheme.id,
          concept: { translation: { de: { name: 'Auth Uncreatable Concept' } } }
        }
      end

      assert_response :unauthorized
      assert_nil DataCycleCore::Concept.find_by(internal_name: 'Auth Uncreatable Concept')
    end
  end
end
