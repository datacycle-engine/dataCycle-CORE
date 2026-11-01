# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # The concurrency key is the only thing UniqueApplicationJob dedups by, so what it does and does not
  # distinguish decides which enqueues collapse into one job.
  class CacheInvalidationDestroyJobTest < DataCycleCore::TestCases::ActiveSupportTestCase
    ALIAS_ID = '00000000-0000-0000-0000-000000000001'
    THING_IDS = Array.new(3) { |i| "00000000-0000-0000-0000-00000000010#{i}" }

    def key_for(things_ids, method_name: 'update_things_search', system_names: nil)
      DataCycleCore::CacheInvalidationDestroyJob
        .new('DataCycleCore::Concept', ALIAS_ID, method_name, things_ids, system_names)
        .concurrency_key
    end

    # the callers pluck the ids without an ORDER BY, so the same contents can arrive in any order —
    # an order-sensitive key would stop deduplicating exactly for the large sets that need it most
    test 'the key identifies the set of contents, not the order they arrive in' do
      assert_equal(key_for(THING_IDS), key_for(THING_IDS.reverse))
    end

    test 'a different set of contents gets a different key' do
      assert_not_equal(key_for(THING_IDS), key_for(THING_IDS.take(2)))
    end

    test 'the same contents on a different side effect get different keys' do
      assert_not_equal(key_for(THING_IDS), key_for(THING_IDS, method_name: 'update_things_computed_properties'))
    end

    # a queued job for fewer receivers must not swallow an enqueue meant for more
    test 'the same contents for other receivers get a different key' do
      assert_not_equal(key_for(THING_IDS, system_names: ['Destroy Job ES A']), key_for(THING_IDS, system_names: ['Destroy Job ES A', 'Destroy Job ES B']))
    end

    test 'the key identifies the set of receivers, not the order they arrive in' do
      assert_equal(key_for(THING_IDS, system_names: ['Destroy Job ES A', 'Destroy Job ES B']), key_for(THING_IDS, system_names: ['Destroy Job ES B', 'Destroy Job ES A']))
    end

    # solid_queue_jobs.concurrency_key is btree-indexed and rejects an index row over 2704 bytes,
    # which joined UUIDs pass at roughly 72 ids
    test 'the key stays well under the indexed column limit for any number of contents' do
      assert_operator(key_for(Array.new(20_000) { SecureRandom.uuid }).bytesize, :<, 2704)
    end

    # the rename path resolves its contents inside the job and enqueues without any
    test 'an empty content list yields a stable key' do
      assert_equal(key_for(nil), key_for([]))
    end

    # every caller enqueues update_things_search beside this one and nothing that invalidates —
    # Concept#invalidate_things_cache hangs off after_update. The payload of a linking
    # content is cached under its own timestamps, which a classification change never moves, so
    # without the invalidation the re-export ships exactly what the receiver already has.
    test 'the linking contents are invalidated before the re-export goes out' do
      image = create_content('Bild', { name: 'Destroy Job Image' })
      article = create_content('Artikel', { name: 'Destroy Job Article', image: [image.id] })
      cache_valid_since = DataCycleCore::Thing.find(article.id).cache_valid_since
      seen = nil

      DataCycleCore::RelatedWebhooksJob.stub(:perform_later, ->(*) {}) do
        DataCycleCore::Webhook::Update.stub(:execute_all, ->(*, **) { seen = DataCycleCore::Thing.find(article.id).cache_valid_since }) do
          DataCycleCore.stub(:webhooks, ['Destroy Job ES']) do
            DataCycleCore::CacheInvalidationDestroyJob.perform_now('DataCycleCore::Concept', ALIAS_ID, 'execute_things_webhooks_destroy', [image.id])
          end
        end
      end

      assert_operator seen, :>, cache_valid_since
    end

    # a save that prevents every webhook, or whose only receiver is the system an import came from,
    # still has to invalidate what it unlinked
    test 'an empty receiver list invalidates the contents and what links them without re-exporting' do
      image = create_content('Bild', { name: 'Destroy Job Silent Image' })
      article = create_content('Artikel', { name: 'Destroy Job Silent Article', image: [image.id] })
      [image, article].each { |content| content.update_column(:cache_valid_since, 1.hour.ago) }
      before = DataCycleCore::Thing.where(id: [image.id, article.id]).pluck(:id, :cache_valid_since).to_h
      exported = []

      DataCycleCore::Webhook::Update.stub(:execute_all, ->(content, **) { exported << content.id }) do
        DataCycleCore.stub(:webhooks, ['Destroy Job ES']) do
          DataCycleCore::CacheInvalidationDestroyJob.perform_now('DataCycleCore::Thing', image.id, 'execute_things_webhooks_destroy', [image.id], [])
        end
      end

      after = DataCycleCore::Thing.where(id: [image.id, article.id]).pluck(:id, :cache_valid_since).to_h

      assert_empty exported
      assert_operator after[image.id], :>, before[image.id]
      assert_operator after[article.id], :>, before[article.id]
    end
  end
end
