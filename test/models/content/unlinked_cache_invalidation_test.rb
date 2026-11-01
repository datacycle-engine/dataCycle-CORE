# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Content
    # A save deletes the rows of a removed link before its jobs walk, so the walk from the unlinking
    # content no longer reaches the content that lost the link (#28902).
    class UnlinkedCacheInvalidationTest < DataCycleCore::TestCases::ActiveSupportTestCase
      test 'unlinking invalidates the content that read the link back' do
        linking, linked = linked_pair('Basic')
        age_cache(linked)
        before = cache_valid_since_of(linked)

        update_content(linking, { linked_thing: [] })

        assert_operator cache_valid_since_of(linked), :>, before
      end

      # the jobs of the save gate on the unlinking content having a rendering parent, which it
      # lost together with the link
      test 'the unlinked content is invalidated although the unlinking content has no rendering parent' do
        linking, linked = linked_pair('Gate')

        DataCycleCore.stub(:webhooks, ['Unlink ES A']) do
          assert_enqueued_with(job: DataCycleCore::CacheInvalidationDestroyJob, args: [DataCycleCore::Thing.name, linking.id, 'execute_things_webhooks_destroy', [linked.id], ['Unlink ES A']]) do
            linking.set_data_hash(data_hash: { linked_thing: [] })
          end
        end

        assert_no_enqueued_jobs(only: DataCycleCore::CacheInvalidationJob)
      end

      # an import sets webhook_source on what it saves, and what it unlinks must not go back to that
      # system either, any more than the contents linking the unlinked one
      test 'the unlinked content and what links it are re-exported, but not to the system the save came from' do
        linking, linked = linked_pair('Export')
        create_content('POI', { name: 'Unlink Export Parent', linked_thing: [linked.id] })
        exported = []
        fan_outs = []

        DataCycleCore.stub(:webhooks, ['Unlink ES A', 'Unlink ES B']) do
          DataCycleCore::Webhook::Update.stub(:execute_all, ->(content, **) { exported << [content.id, DataCycleCore::Webhook::Base.available_system_names(content)] }) do
            DataCycleCore::RelatedWebhooksJob.stub(:perform_later, ->(*args) { fan_outs << args }) do
              linking.webhook_source = 'Unlink ES A'
              update_content(linking, { linked_thing: [] })
            end
          end
        end

        assert_includes exported, [linked.id, ['Unlink ES B']]
        assert_includes fan_outs, [[linked.id], nil, ['Unlink ES B'], false]
      end

      test 'a save preventing every webhook invalidates the unlinked content and re-exports nothing' do
        linking, linked = linked_pair('Prevented')
        age_cache(linked)
        before = cache_valid_since_of(linked)
        exported = []

        DataCycleCore.stub(:webhooks, ['Unlink ES A']) do
          DataCycleCore::Webhook::Update.stub(:execute_all, ->(content, **) { exported << content.id }) do
            linking.prevent_webhooks = true
            update_content(linking, { linked_thing: [] })
          end
        end

        assert_not_includes exported, linked.id
        assert_operator cache_valid_since_of(linked), :>, before
      end

      # an embedded content unlinks from its own set_linked, so it carries the receivers of the save it is
      # part of: the source and the allowed receivers both narrow them
      test 'an unlink inside an embedded content is re-exported to the receivers of the saving content' do
        embedding, embedded, kept, dropped = embedded_text_links('Embedded')

        DataCycleCore.stub(:webhooks, ['Unlink ES A', 'Unlink ES B', 'Unlink ES C']) do
          assert_enqueued_with(job: DataCycleCore::CacheInvalidationDestroyJob, args: [DataCycleCore::Thing.name, embedded.id, 'execute_things_webhooks_destroy', [dropped.id], ['Unlink ES B']]) do
            embedding.webhook_source = 'Unlink ES A'
            embedding.allowed_webhooks = ['Unlink ES A', 'Unlink ES B']
            drop_text_link(embedding, embedded, kept)
          end
        end
      end

      test 'an unlink inside an embedded content of a save preventing every webhook is not re-exported' do
        embedding, embedded, kept, dropped = embedded_text_links('EmbeddedPrevented')

        DataCycleCore.stub(:webhooks, ['Unlink ES A']) do
          assert_enqueued_with(job: DataCycleCore::CacheInvalidationDestroyJob, args: [DataCycleCore::Thing.name, embedded.id, 'execute_things_webhooks_destroy', [dropped.id], []]) do
            embedding.prevent_webhooks = true
            drop_text_link(embedding, embedded, kept)
          end
        end
      end

      test 'an unlink inside an embedded content keeps the opt-out of the saving content' do
        embedding, embedded, kept, = embedded_text_links('EmbeddedOptOut')

        assert_no_enqueued_jobs(only: DataCycleCore::CacheInvalidationDestroyJob) do
          drop_text_link(embedding, embedded, kept, invalidate_related_cache: false)
        end
      end

      # a dropped embedded content takes its links with it, so no set_linked runs for them
      test 'dropping an embedded content invalidates the content its text links' do
        embedding, _, linked = embedded_text_links('Dropped', ['Linked'])
        age_cache(linked)
        before = cache_valid_since_of(linked)

        update_content(embedding, { additional_information: [] })

        assert_operator cache_valid_since_of(linked), :>, before
      end

      test 'an embedded content dropped from a save is re-exported to the receivers of the saving content' do
        embedding, embedded, linked = embedded_text_links('DroppedExport', ['Linked'])

        DataCycleCore.stub(:webhooks, ['Unlink ES A', 'Unlink ES B']) do
          assert_enqueued_with(job: DataCycleCore::CacheInvalidationDestroyJob, args: [DataCycleCore::Thing.name, embedded.id, 'execute_things_webhooks_destroy', [linked.id], ['Unlink ES B']]) do
            embedding.webhook_source = 'Unlink ES A'
            embedding.set_data_hash(data_hash: { additional_information: [] })
          end
        end
      end

      test 'an embedded content destroyed with its parent is re-exported to the receivers of the parent' do
        embedding, embedded, linked = embedded_text_links('DestroyedParent', ['Linked'])

        DataCycleCore.stub(:webhooks, ['Unlink ES A', 'Unlink ES B']) do
          assert_enqueued_with(job: DataCycleCore::CacheInvalidationDestroyJob, args: [DataCycleCore::Thing.name, embedded.id, 'execute_things_webhooks_destroy', [linked.id], ['Unlink ES B']]) do
            embedding.webhook_source = 'Unlink ES A'
            embedding.destroy
          end
        end
      end

      test 'an embedded content dropped from a save opting out of the related cache invalidation enqueues none' do
        embedding, = embedded_text_links('DroppedOptOut', ['Linked'])

        assert_no_enqueued_jobs(only: DataCycleCore::CacheInvalidationDestroyJob) do
          embedding.set_data_hash(data_hash: { additional_information: [] }, invalidate_related_cache: false)
        end
      end

      # the walk of a top-level destroy runs while its links still exist
      test 'a destroyed top-level content leaves the contents reading its links back to its own walk' do
        linking, linked = linked_pair('Destroyed')
        age_cache(linked)
        before = cache_valid_since_of(linked)

        assert_no_enqueued_jobs(only: DataCycleCore::CacheInvalidationDestroyJob) do
          linking.destroy
        end

        assert_operator cache_valid_since_of(linked), :>, before
      end

      test 'what renders the unlinked content is invalidated with it' do
        linking, linked = linked_pair('Ancestor')
        parent = create_content('POI', { name: 'Unlink Ancestor Parent', linked_thing: [linked.id] })
        age_cache(parent)
        before = cache_valid_since_of(parent)

        update_content(linking, { linked_thing: [] })

        assert_operator cache_valid_since_of(parent), :>, before
      end

      # POI#tour is api-disabled, so no waypoint renders its tour and unlinking one changes nothing it
      # shows (#52182)
      test 'a waypoint unlinked from its tour is left alone' do
        kept = create_content('POI', { name: 'Unlink Waypoint Kept' })
        dropped = create_content('POI', { name: 'Unlink Waypoint Dropped' })
        tour = create_content('Tour', { name: 'Unlink Waypoint Tour', waypoint: [kept.id, dropped.id] })

        assert_no_enqueued_jobs(only: DataCycleCore::CacheInvalidationDestroyJob) do
          tour.set_data_hash(data_hash: { waypoint: [kept.id] })
        end
      end

      # Artikel#image is stored without an inverse_of, so the removed image reads nothing back
      test 'a link without an inverse relation enqueues no job for the unlinked contents' do
        image = create_content('Bild', { name: 'Unlink Plain Image' })
        article = create_content('Artikel', { name: 'Unlink Plain Article', image: [image.id] })

        assert_no_enqueued_jobs(only: DataCycleCore::CacheInvalidationDestroyJob) do
          article.set_data_hash(data_hash: { image: [] })
        end
      end

      test 'a save opting out of the related cache invalidation enqueues none' do
        linking, = linked_pair('OptOut')

        assert_no_enqueued_jobs(only: DataCycleCore::CacheInvalidationDestroyJob) do
          linking.set_data_hash(data_hash: { linked_thing: [] }, invalidate_related_cache: false)
        end
      end

      # a forced update skips the diff, which is why the removed contents are read where the rows go
      test 'a forced update invalidates the unlinked content too' do
        linking, linked = linked_pair('Forced')
        age_cache(linked)
        before = cache_valid_since_of(linked)

        linking.set_data_hash(data_hash: { linked_thing: [] }, force_update: true)
        perform_enqueued_jobs

        assert_operator cache_valid_since_of(linked), :>, before
      end

      test 'a save that only adds links enqueues no job for unlinked contents' do
        linking, linked = linked_pair('Added')
        other = create_content('POI', { name: 'Unlink Added Other' })

        assert_no_enqueued_jobs(only: DataCycleCore::CacheInvalidationDestroyJob) do
          linking.set_data_hash(data_hash: { linked_thing: [linked.id, other.id] })
        end
      end

      private

      # POI#linked_thing is stored with inverse_of: is_linked_to, which POI renders
      # @return [Array<DataCycleCore::Thing>] the linking content and the content it links
      def linked_pair(label)
        linked = create_content('POI', { name: "Unlink #{label} Linked" })
        linking = create_content('POI', { name: "Unlink #{label} Linking", linked_thing: [linked.id] })

        [linking, linked]
      end

      # creating the link invalidated the content already, so it starts from an old timestamp
      def age_cache(content)
        content.update_column(:cache_valid_since, 1.hour.ago)
      end

      def cache_valid_since_of(content)
        DataCycleCore::Thing.find(content.id).cache_valid_since
      end

      # Ergänzende Information links from its description through the computed linked_in_text (inverse_of:
      # linked_to_text, which POI renders). Two links by default: a text drops one only while it keeps
      # another, as an empty compute keeps the stored ones.
      # @return [Array<DataCycleCore::Thing>] the embedding content, the embedded one, then one linked content per name
      def embedded_text_links(label, names = ['Kept', 'Dropped'])
        linked = names.map { |name| create_content('POI', { name: "Unlink #{label} #{name}" }) }
        embedding = create_content('POI', { name: "Unlink #{label} Embedding", additional_information: [{ name: "Unlink #{label} Info", description: text_links(*linked) }] })

        [embedding, embedding.additional_information.first, *linked]
      end

      def drop_text_link(embedding, embedded, kept, **)
        embedding.set_data_hash(data_hash: { additional_information: [{ id: embedded.id, name: embedded.name, description: text_links(kept) }] }, **)
      end

      def text_links(*contents)
        contents.map { |content| "<span class=\"dc--contentlink\" data-href=\"#{content.id}\">#{content.name}</span>" }.join(' ')
      end
    end
  end
end
