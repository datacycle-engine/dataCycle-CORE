# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Content
    module Attributes
      # [#51679] An update computes what depends on the attributes its diff changes, and an empty
      # parameter never shows up in a diff; a create therefore computes every computed property of the
      # template, whatever its parameters hold.
      class ComputedOnCreateTest < DataCycleCore::TestCases::ActiveSupportTestCase
        MARKER_VALUES = { 'inline_marker' => 'inline', 'after_save_marker' => 'after_save', 'async_marker' => 'async' }.freeze
        MARKERS = MARKER_VALUES.keys.freeze

        # The property keys String.value was asked for while the block ran. The real method is
        # captured before it is stubbed, so each counted call still computes.
        def computed_keys_while(&)
          keys = []
          original = DataCycleCore::Utility::Compute::String.method(:value)
          counting = lambda { |**args|
            keys.push(args[:key])
            original.call(**args)
          }

          DataCycleCore::Utility::Compute::String.stub(:value, counting, &)

          keys
        end

        def markers_of(content)
          content.reload.get_data_hash.slice(*MARKERS)
        end

        test 'a create computes every deferral, although the parameter of each one stays empty' do
          article = create_content('Create-Compute-Article', { 'name' => 'Alles beim Anlegen' })

          assert_equal(MARKER_VALUES, markers_of(article))
        end

        # the editor sends translated attributes under :translations, where create_internal_object
        # drops blank values - the empty parameter is not even a key of the data hash
        test 'a create through DataHashService computes them as well' do
          article = DataCycleCore::DataHashService.create_internal_object('Create-Compute-Article', { translations: { de: { name: 'Aus dem Editor', note: '' } } }, nil)
          perform_enqueued_jobs

          assert_equal(MARKER_VALUES, markers_of(article))
        end

        # the deferred passes start from an empty data hash, so the create must not hand them a key the
        # caller has set: they would compute it over the caller's value
        test 'a create keeps the values a caller sets for computed properties' do
          imported = MARKERS.index_with('importiert')
          article = create_content('Create-Compute-Article', { 'name' => 'Vom Import', **imported })

          assert_equal(imported, markers_of(article))
        end

        test 'an update computes only what depends on the attributes it changes' do
          article = create_content('Create-Compute-Article', { 'name' => 'Später geändert' })
          keys = computed_keys_while { update_content(article, { 'name' => 'Später geändert, neu' }) }

          assert_empty(keys)
        end
      end
    end
  end
end
