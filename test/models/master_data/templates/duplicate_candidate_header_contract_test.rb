# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module MasterData
    module Templates
      # #47886: the settings of the embedding duplicate rule are checked at template import, where a
      # template author still hears about a typo, rather than ignored at the first save.
      class DuplicateCandidateHeaderContractTest < DataCycleCore::TestCases::ActiveSupportTestCase
        PROPERTIES = {
          id: { type: 'key' },
          external_key: { type: 'string' },
          dummy: { type: 'string' },
          event_schedule: { type: 'schedule' },
          opening_hours_specification: { type: 'opening_time' },
          name: { type: 'string' }
        }.freeze

        def template(duplicate_candidate)
          {
            name: 'Event', type: 'object', content_type: 'entity', schema_ancestors: ['Thing'],
            features: { duplicate_candidate: { allowed: true, module: 'OnlyTitle' }.merge(duplicate_candidate) },
            properties: PROPERTIES
          }
        end

        def errors(duplicate_candidate)
          TemplateHeaderContract.new.call(data: template(duplicate_candidate)).errors.to_h.dig(:data, :features, :duplicate_candidate)
        end

        # The header contract sees only the properties it declares, the validator the whole template.
        def schedule_errors(duplicate_candidate)
          validator = TemplateValidator.new(templates: [{ set: 'test', name: 'Event', data: template(duplicate_candidate) }])
          validator.validate.grep(/overlapping_schedule/)
        end

        test 'valid settings pass' do
          assert_nil errors(judge: 'OpenRouter Dublettenprüfung', parameters: { max_vector_distance: 0.15, max_geo_distance: 250, overlapping_schedule: 'event_schedule' })
          assert_nil errors(judge: false)
        end

        test 'a judge is the name of an external system or false' do
          [true, '', 12].each do |value|
            assert_not_nil errors(judge: value), "judge #{value.inspect} passed validation"
          end
        end

        # The contract sees no external system, the validator the configured ones.
        test 'a judge names a configured external system' do
          judge_errors = lambda do |judge|
            ImportExternalSystems.stub(:configured_names, ['OpenRouter Dublettenprüfung']) do
              TemplateValidator.new(templates: [{ set: 'test', name: 'Event', data: template(judge:) }]).validate.grep(/judge/)
            end
          end

          assert_empty judge_errors.call('OpenRouter Dublettenprüfung')
          assert_empty judge_errors.call(false)
          assert_match(/"Typo"/, judge_errors.call('Typo').first)
        end

        test 'the distances are positive numbers' do
          [0, -1, '0.15', 'abc'].each do |value|
            assert_not_nil errors(parameters: { max_vector_distance: value }), "max_vector_distance #{value.inspect} passed validation"
            assert_not_nil errors(parameters: { max_geo_distance: value }), "max_geo_distance #{value.inspect} passed validation"
          end
        end

        # A cosine distance of 1 is two unrelated texts; 15 or 85 is a score of the 0-100 scale the
        # rest of the duplicate feature speaks, which would pair every neighbour at a negative score
        # and send each pair to the judge.
        test 'the vector distance is a cosine distance of at most 1' do
          assert_nil errors(parameters: { max_vector_distance: 1 })
          [1.5, 15, 85].each do |value|
            assert_match(/at most 1/, errors(parameters: { max_vector_distance: value }).to_s, "max_vector_distance #{value.inspect} passed validation")
          end
          assert_nil errors(parameters: { max_geo_distance: 1500 }), 'a radius is in metres'
        end

        test 'the overlapping schedule names a schedule property of the template' do
          assert_empty schedule_errors(parameters: { overlapping_schedule: 'event_schedule' })
          assert_not_empty schedule_errors(parameters: { overlapping_schedule: 'name' }), 'a string property passed as a schedule'
          assert_not_empty schedule_errors(parameters: { overlapping_schedule: 'opening_hours' }), 'an unknown property passed'
          assert_not_nil errors(parameters: { overlapping_schedule: ['event_schedule'] }), 'a list passed as a name'
        end

        # Opening hours are dates too, of another type, which the rule does not read.
        test 'the message for another type of dates names the type the rule reads' do
          message = schedule_errors(parameters: { overlapping_schedule: 'opening_hours_specification' }).first

          assert_match(/type opening_time/, message)
          assert_match(/type schedule/, message)
        end
      end
    end
  end
end
