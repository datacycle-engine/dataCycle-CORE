# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Content
    class CachedRelatedContentsTest < DataCycleCore::TestCases::ActiveSupportTestCase
      before(:all) do
        @first_waypoint = create_content('POI', { name: 'Cached Related First Waypoint' })
        @second_waypoint = create_content('POI', { name: 'Cached Related Second Waypoint' })
        @tour = create_content('Tour', { name: 'Cached Related Tour', waypoint: [@first_waypoint.id, @second_waypoint.id] })

        @linked = create_content('POI', { name: 'Cached Related Linked' })
        @linking = create_content('POI', { name: 'Cached Related Linking', linked_thing: [@linked.id] })
      end

      # POI#tour reads Tour#waypoint back and is api-disabled, so no waypoint renders its tour: climbing
      # it carried one waypoint's change to every other waypoint of the tour (#52182)
      test 'a waypoint reaches the tour rendering it, not the other waypoints' do
        walked = @first_waypoint.with_cached_related_contents.pluck(:id)

        assert_includes walked, @tour.id
        assert_not_includes walked, @second_waypoint.id
      end

      test 'a tour reaches none of the waypoints it links' do
        assert_equal [@tour.id], @tour.with_cached_related_contents.pluck(:id)
      end

      test 'a link read back from the other side is climbed where the linking content renders it' do
        assert_includes @linking.with_cached_related_contents.pluck(:id), @linked.id
      end

      test 'the fan-out from a waypoint leaves the other waypoints alone' do
        assert_equal [@tour.id], @first_waypoint.related_webhook_contents.pluck(:id)
      end

      # the gate of the invalidation and fan-out jobs, which would walk to nothing from the tour
      test 'a tour linked only by its waypoints has no cached related contents, though contents link it' do
        assert_not @tour.cached_related_contents?
        assert_predicate @tour, :linked_by_contents?
      end

      test 'a waypoint has the tour rendering it as a cached related content' do
        assert_predicate @first_waypoint, :cached_related_contents?
      end

      # what computes values or duplicate candidates from the tour is found over every link, rendered or not
      test 'saving a tour linked only by its waypoints updates what depends on it, but invalidates and re-exports nothing' do
        tour = create_content('Tour', { name: 'Cached Related Saved Tour', waypoint: [@second_waypoint.id] })
        clear_enqueued_jobs

        # a receiver to fan out to, else RelatedWebhooks.enqueue drops the job whatever the gate says
        DataCycleCore.stub(:webhooks, ['Cached Related Receiver']) do
          tour.stub(:duplicate_candidates_allowed?, true) do
            tour.set_data_hash(data_hash: { 'name' => 'Cached Related Saved Tour Renamed' })
          end
        end

        assert_enqueued_with(job: DataCycleCore::UpdateComputedPropertiesJob)
        assert_enqueued_with(job: DataCycleCore::CheckDependentForDuplicatesJob)
        assert_no_enqueued_jobs(only: DataCycleCore::CacheInvalidationJob)
        assert_no_enqueued_jobs(only: DataCycleCore::RelatedWebhooksJob)
      end

      test 'the bulk fan-out leaves out a tour linked only by its waypoints' do
        DataCycleCore.stub(:webhooks, ['Cached Related Receiver']) do
          assert_no_enqueued_jobs(only: DataCycleCore::RelatedWebhooksJob) do
            DataCycleCore::Content::RelatedWebhooks.fan_out(DataCycleCore::Thing.where(id: @tour.id))
          end
        end
      end

      test 'destroying a tour linked only by its waypoints still recomputes the values depending on it' do
        tour = create_content('Tour', { name: 'Cached Related Destroyed Tour', waypoint: [@second_waypoint.id] })

        DataCycleCore::Thing::PropertyDependency.stub(:id_attribute_hash, { @second_waypoint.id => ['name'] }) do
          tour.destroy_content
        end

        assert_enqueued_with(job: DataCycleCore::DestroyComputedPropertiesJob)
      end

      # @return [Hash{String => Array<String>}] the renderers of the given template schemas
      def inverse_link_renderers(properties_by_template)
        DataCycleCore::ThingTemplate.stub(:pluck, properties_by_template.to_a) do
          DataCycleCore::Content::CachedRelatedContents.inverse_link_renderers
        end
      end

      test 'a link stored on the linking content counts as rendered, even an api-disabled one' do
        renderers = inverse_link_renderers(
          'Tour' => { 'waypoint' => { 'type' => 'linked', 'inverse_of' => 'tour' } },
          'POI (Aggregate)' => { 'tour' => { 'type' => 'linked', 'api' => { 'disabled' => true } } },
          'POI' => { 'tour' => { 'type' => 'linked', 'link_direction' => 'inverse', 'inverse_of' => 'waypoint', 'api' => { 'disabled' => true } } },
          'Unterkunft' => {}
        )

        assert_equal ['POI (Aggregate)'], renderers['tour']
      end

      # the overlay feature api-disables a base property and emits it through <name>_overlay
      test 'an inverse link a virtual property emits counts as rendered' do
        renderers = inverse_link_renderers(
          'Tour' => { 'waypoint' => { 'type' => 'linked', 'inverse_of' => 'tour' } },
          'POI' => {
            'tour' => { 'type' => 'linked', 'link_direction' => 'inverse', 'inverse_of' => 'waypoint', 'api' => { 'disabled' => true } },
            'tour_overlay' => { 'type' => 'linked', 'api' => { 'name' => 'tour' }, 'virtual' => { 'module' => 'Common', 'method' => 'overlay', 'parameters' => ['tour', 'tour_override'] } }
          }
        )

        assert_equal ['POI'], renderers['tour']
      end
    end
  end
end
