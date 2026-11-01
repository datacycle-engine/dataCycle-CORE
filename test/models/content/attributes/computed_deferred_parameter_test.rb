# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Content
    module Attributes
      # [#51643] Compute::Base#load_missing_values resolves the :parameters: a compute has no value
      # for yet, and a parameter that carries a compute of its own is one of those. [#51679] What the
      # running pass computes anyway it computes then, once, into its own data hash; everything else
      # is read from the record - a later pass has the value an earlier one stored, and an update has
      # the value nothing it changed could have made stale.
      class ComputedDeferredParameterTest < DataCycleCore::TestCases::ActiveSupportTestCase
        CHAIN_KEYS = ['chain_parameter', 'chain', 'saved_chain_parameter', 'saved_chain', 'async_chain_parameter', 'async_chain'].freeze

        # The property keys Utility::Compute::Common.copy was asked for while the block ran, in
        # order. The real method is captured before it is stubbed, so each counted call still
        # computes.
        def copied_keys_while(&)
          keys = []
          original = DataCycleCore::Utility::Compute::Common.method(:copy)
          counting = lambda { |**args|
            keys.push(args[:key])
            original.call(**args)
          }

          DataCycleCore::Utility::Compute::Common.stub(:copy, counting, &)

          keys
        end

        def data_hash_of(content)
          content.reload.get_data_hash
        end

        # TestPreparations rather than the ActiveSupportTestCase helper, which drains the queue
        # right after the save - here the save and the job it schedules have to be watched apart.
        def create_article(template_name, name)
          DataCycleCore::TestPreparations.create_content(template_name:, data_hash: { 'name' => name })
        end

        def chain_values_of(content)
          data_hash_of(content).slice(*CHAIN_KEYS)
        end

        # Overwrites stored values without a save, so no compute runs: the state a changed compute
        # module leaves behind until a recompute catches up.
        def store_stale_values!(content, translated: {}, untranslated: {})
          translation = content.translations.find_by(locale: I18n.locale)
          translation.update_columns(content: translation.content.merge(translated)) if translated.present?
          content.update_columns(metadata: content.metadata.merge(untranslated)) if untranslated.present?
          content.reload
        end

        # The create and its async job, without the job the job's own save enqueues for async_chain -
        # left in the queue, the next perform_enqueued_jobs would recompute it on behalf of this setup.
        def create_chain(name)
          create_article('Reader-First-Chain-Article', name).tap do
            perform_enqueued_jobs
            clear_enqueued_jobs
          end
        end

        test 'the compute.after_save pass reads the inline value the same save stored' do
          article = nil
          keys = copied_keys_while { article = create_article('Deferred-Compute-Article', 'Nach dem Speichern') }

          assert_equal('Nach dem Speichern', data_hash_of(article)['after_save_copy'])
          assert_equal(1, keys.count('after_save_copy'), 'the compute.after_save property has to be computed once')
          assert_equal(1, keys.count('inline_copy'), 'its parameter was computed by the inline pass of this save and must not be computed again')
        end

        test 'the compute.async job reads the inline value the save stored' do
          article = create_article('Deferred-Compute-Article', 'Im Job')
          keys = copied_keys_while { perform_enqueued_jobs }

          assert_equal('Im Job', data_hash_of(article)['async_copy'])
          assert_equal(1, keys.count('async_copy'), 'the compute.async property has to be computed once')
          assert_equal(0, keys.count('inline_copy'), 'its parameter was computed by the save that scheduled it and must not be computed again')
        end

        # Nothing is stored for either link on a create, so each pass computes the parameter for the
        # reader that came first - and keeps it, rather than computing it again when it gets there.
        test 'a create computes the parameter its reader reached first once, in every deferral' do
          article = nil
          keys = copied_keys_while do
            article = create_article('Reader-First-Chain-Article', 'Kette beim Anlegen')
            perform_enqueued_jobs
          end

          assert_equal(CHAIN_KEYS.sort, keys.sort)
          assert_equal(CHAIN_KEYS.index_with('Kette beim Anlegen'), chain_values_of(article))
        end

        test 'an update of what only the reader depends on reads the parameter it stored' do
          article = create_chain('Notiz geändert')
          keys = copied_keys_while { update_content(article, { 'note' => 'Eine Notiz' }) }

          assert_equal(['async_chain', 'chain', 'saved_chain'], keys.sort)
          assert_equal(CHAIN_KEYS.index_with('Notiz geändert'), chain_values_of(article))
        end

        test 'an update of what the parameter depends on computes it once, in every deferral' do
          article = create_chain('Name vorher')
          keys = copied_keys_while { update_content(article, { 'name' => 'Name nachher' }) }

          assert_equal(CHAIN_KEYS.sort, keys.sort)
          assert_equal(CHAIN_KEYS.index_with('Name nachher'), chain_values_of(article))
        end

        # an explicit recompute is asked for keys, not for the parameters those happen to read
        test 'an explicit recompute reads the parameter it was not asked for' do
          article = create_chain('Nur der Leser')
          keys = copied_keys_while { article.update_computed_values(keys: ['chain', 'async_chain']) }

          assert_equal(['chain', 'async_chain'], keys)
          assert_equal(CHAIN_KEYS.index_with('Nur der Leser'), chain_values_of(article))
        end

        test 'an explicit recompute of a reader and its parameter computes each once' do
          article = create_chain('Beide')
          keys = copied_keys_while { article.update_computed_values(keys: ['chain', 'chain_parameter']) }

          assert_equal(['chain_parameter', 'chain'], keys)
        end

        # second_link is not asked for, but the pass recomputes its input first_link: computed from
        # the stored second_link, third_link would be stale, and the save storing the new first_link
        # recomputes second_link but no longer third_link, which that save's data hash already holds.
        test 'an explicit recompute computes a parameter whose input it recomputes' do
          article = create_article('Three-Link-Chain-Article', 'Frisch')
          store_stale_values!(article, translated: { 'first_link' => 'Veraltet', 'second_link' => 'Veraltet', 'third_link' => 'Veraltet' })

          article.update_computed_values(keys: ['third_link', 'first_link'])

          assert_equal({ 'first_link' => 'Frisch', 'second_link' => 'Frisch', 'third_link' => 'Frisch' }, data_hash_of(article).slice('first_link', 'second_link', 'third_link'))
        end

        # A save adding a locale also selects what depends on untranslated attributes, and its pass
        # skips notice, none of whose inputs is part of the new locale's data. score reads the stored
        # notice then: rendered in en and kept, notice would overwrite the value all locales share.
        test 'a save adding a locale reads the untranslated parameter its pass skips' do
          article = DataCycleCore::TestPreparations.create_content(template_name: 'Locale-Chain-Article', data_hash: { 'name' => 'Neue Sprache', 'holder' => 'Halter' })

          I18n.with_locale(:en) { article.set_data_hash(data_hash: { 'name' => 'New locale' }) }

          assert_equal('de-Halter', article.reload.notice)
          assert_equal('de-Halter', I18n.with_locale(:en) { article.reload.score })
        end

        # update_computed_values gives the first available locale every key and the others only the
        # translated ones, so that locale's pass has to run first: the other locales' readers take the
        # untranslated parameter from the record, where it has to be stored already.
        test 'an explicit recompute stores an untranslated parameter before another locale reads it' do
          article = DataCycleCore::TestPreparations.create_content(template_name: 'Locale-Chain-Article', data_hash: { 'name' => 'Reihenfolge', 'holder' => 'Halter' })
          I18n.with_locale(:en) { article.set_data_hash(data_hash: { 'name' => 'Order' }) }
          store_stale_values!(article, untranslated: { 'notice' => 'Veraltet' })

          I18n.with_locale(:en) { article.update_computed_values(keys: ['score', 'notice']) }

          assert_equal('en-Halter', article.reload.notice)
          assert_equal('en-Halter', I18n.with_locale(:de) { article.reload.score })
        end
      end
    end
  end
end
