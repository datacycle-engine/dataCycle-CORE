# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Abilities
    # #47880: the score under a similar image is a calibration detail, so only system_admin sees it.
    # The integration test covers the frame; this guards the grant, i.e. that the permission really
    # is exclusive to that role.
    class SimilarityScorePermissionTest < DataCycleCore::TestCases::ActiveSupportTestCase
      def ability_for(role_name)
        role = DataCycleCore::Role.find_by(name: role_name)

        assert_not_nil role, "role #{role_name} is missing from the test database"

        DataCycleCore::Ability.new(DataCycleCore::User.new(role:))
      end

      test 'system_admin may see the score of a similar image' do
        assert ability_for('system_admin').can?(:show_similarity_score, DataCycleCore::Thing)
      end

      test 'every other role may not see the score of a similar image' do
        (DataCycleCore::Role.pluck(:name) - ['system_admin']).each do |role_name|
          assert_not ability_for(role_name).can?(:show_similarity_score, DataCycleCore::Thing), "#{role_name} must not see similarity scores"
        end
      end
    end
  end
end
