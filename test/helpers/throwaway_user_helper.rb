# frozen_string_literal: true

module DataCycleCore
  module ThrowawayUserHelper
    def build_throwaway_user(**overrides)
      attrs = DataCycleCore::TestPreparations.load_dummy_data_hash('users', 'user').merge(
        'email' => "throwaway_#{Time.now.getutc.to_f}@datacycle.at",
        'confirmed_at' => 1.day.ago
      ).merge(overrides.transform_keys(&:to_s))

      DataCycleCore::User.create!(attrs)
    end

    def build_api_user(role_name, **)
      build_throwaway_user(role_id: DataCycleCore::Role.find_by(name: role_name).id, access_token: SecureRandom.hex, **)
    end
  end
end

ActiveSupport.on_load(:active_support_test_case) { include DataCycleCore::ThrowawayUserHelper }
