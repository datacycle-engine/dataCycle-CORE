# frozen_string_literal: true

module DataCycleCore
  # Shared setup of the DeleteContentsSafe tests (test/models/generic/common/delete_contents_safe*_test.rb):
  # the step under test, its utility object and raw items as ImportData#delete_data hands them over.
  module DeleteContentsSafeTestHelper
    extend ActiveSupport::Concern

    DummyUtilityObject = Struct.new(:external_source, :step_name) do
      def step_config(config)
        (config || {}).with_indifferent_access
      end

      # every locale, as ExternalSystem#add_locales_for_step! defaults a step's locales
      def locales
        I18n.available_locales
      end
    end
    RawItem = Struct.new(:dumped) do
      def dump
        dumped
      end
    end

    included do
      before(:all) do
        @subject = DataCycleCore::Generic::Common::DeleteContentsSafe
        @local_system = DataCycleCore::ExternalSystem.find_by(identifier: 'local-system')
        @importing_system = DataCycleCore::ExternalSystem.find_by(identifier: 'remote-system')
        @utility_object = DummyUtilityObject.new(@local_system, 'delete_safe')
      end
    end

    # raw_data items respond to #dump → { locale => { path => external_key, 'deleted_at' => time } }
    def raw_for(*keys)
      keys.map { |key| RawItem.new({ de: { 'id' => key, 'deleted_at' => Time.zone.now } }) }
    end

    # a raw item the source delivered in de and en and dropped in both
    def raw_deleted_in_all(key)
      [RawItem.new([:de, :en].index_with { { 'id' => key, 'deleted_at' => Time.zone.now } })]
    end

    # @return [Array<Hash>] the payloads of the counter events of +result+ the block publishes
    def counted(result, &)
      events = []
      ActiveSupport::Notifications.subscribed(->(_name, _s, _f, _id, payload) { events << payload }, DataCycleCore::Generic::Common::ImportCounters::EVENTS[result], &)
      events
    end
  end
end
