# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Feature
    # #47886: dc:features:validate checks the settings features.yml gives the duplicate rules of
    # every template. The import checks a template's own settings only, and a judge is otherwise
    # looked up by the first check of a save, where a typo means no judge and a line in the log.
    class DuplicateCandidateConfigurationTest < DataCycleCore::TestCases::ActiveSupportTestCase
      SYSTEMS = ['OpenRouter Dublettenprüfung'].freeze

      def errors(settings)
        configuration = ActiveSupport::HashWithIndifferentAccess.new(enabled: true, **settings)

        DuplicateCandidate.stub(:configuration, configuration) do
          DataCycleCore::MasterData::ImportExternalSystems.stub(:configured_names, SYSTEMS) { DuplicateCandidate.configuration_errors }
        end
      end

      test 'valid settings pass' do
        assert_empty errors(judge: SYSTEMS.first, parameters: { max_vector_distance: 0.15, max_geo_distance: 250, overlapping_schedule: 'event_schedule' })
        assert_empty errors(parameters: { similarity_min_score: 0.8, name_min_score: 0.6 })
        assert_empty errors(judge: false)
        assert_empty errors({})
      end

      test 'a judge is the name of a configured external system, or false' do
        assert_match(/"Typo"/, errors(judge: 'Typo').join)

        [true, '', 12].each do |value|
          assert_not_empty errors(judge: value), "judge #{value.inspect} passed validation"
        end
      end

      test 'the settings in features.yml have the bounds of a template' do
        assert_match(/at most 1/, errors(parameters: { max_vector_distance: 15 }).join)
        assert_not_empty errors(parameters: { max_geo_distance: 0 }), 'a radius of 0 passed validation'
        assert_not_empty errors(parameters: { similarity_min_score: 80 }), 'a score of the 0-100 scale passed as a trigram similarity'
        assert_not_empty errors(parameters: { name_min_score: 80 }), 'a score of the 0-100 scale passed as a trigram similarity'
        assert_not_empty errors(parameters: { overlapping_schedule: ['event_schedule'] }), 'a list passed as a name'
        assert_not_empty errors(parameters: 'max_vector_distance: 0.15'), 'a string passed as the settings'
      end

      # The task asks every enabled feature, and the others answer that nothing is wrong.
      test 'dc:features:validate fails with what is wrong with the settings' do
        DataCycleCore::RakeTaskService.load_tasks
        validate = -> { DataCycleCore::RakeTaskService.invoke('dc:features:validate') }

        assert_match(/looks good/, capture_io(&validate).first)

        output, = DuplicateCandidate.stub(:configuration_errors, ['judge "Typo" is the name of no configured external system']) do
          capture_io { assert_raises(SystemExit, &validate) }
        end

        assert_match(/invalid settings: duplicate_candidate: judge "Typo"/, output)
      end

      test 'the configured external systems are read from their YAML files' do
        names = DataCycleCore::MasterData::ImportExternalSystems.configured_names(paths: [Rails.root.join('..', 'fixtures', 'external_systems')])

        assert_includes names, 'Local-System'
      end
    end
  end
end
