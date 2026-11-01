# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Api
    module V4
      module Mcp
        # The geo cascade itself is checked in test/models/data_cycle_core/mcp/geo_scope_test.rb.
        # What matters here is the tool layer above it: that the place filter takes effect within the
        # endpoint scope, that an UNRESOLVABLE place appears as such in the response (rather than
        # passing as an unfiltered total), and that resolve_place makes the same result queryable up
        # front.
        class McpPlaceTest < DataCycleCore::TestCases::ActionDispatchIntegrationTest
          include DataCycleCore::McpEndpointTestHelper

          # @concept_scheme ('Tags') serves as the resolution tree here and @concept as the place: @content1
          # carries this classification, @content2 none -- so stage 1 of the cascade matches exactly
          # one content without a geo tree of its own being needed.
          def with_tags_as_geo_tree
            stub_geo_scope_feature(resolution_trees: [@concept_scheme.name])
            yield
          ensure
            reset_geo_scope_feature
          end

          test 'search_contents place filters within the endpoint and reports the resolved concept' do
            with_tags_as_geo_tree do
              result = call_tool('search_contents', { 'place' => @concept.internal_name })
              place = result.dig('applied_filters', 'place')

              assert_equal 1, result['count']
              assert_equal @content1.id, result.dig('items', 0, 'id')
              assert place['resolved']
              assert_equal @concept.internal_name, place['requested']
              assert_equal [{ 'id' => @concept.id, 'concept_scheme' => @concept_scheme.name, 'path' => @concept.full_path.delete_prefix("#{@concept_scheme.name} > ") }], place['concepts']
            end
          end

          # coverage assigns the hits to the stage that carried them -- a number from :address rests
          # on weaker evidence than one from :classification. It hangs on the same switch as the step
          # log because it has the same kind of cost: one COUNT per cascade stage. Without that
          # coupling, EVERY search with place paid three extra aggregates for a value needed only when
          # putting a number in context.
          test 'search_contents reports place coverage per cascade stage only when explain is requested' do
            with_tags_as_geo_tree do
              explained = call_tool('search_contents', { 'place' => @concept.internal_name, 'explain' => true })

              assert_equal 1, explained.dig('applied_filters', 'place', 'coverage', 'classification')
              assert_equal 0, explained.dig('applied_filters', 'place', 'coverage', 'address')
              # The place step appears in the log too, with the resolved place as its detail.
              assert_includes explained.dig('applied_filters', 'explain').pluck('filter'), 'place'

              plain = call_tool('search_contents', { 'place' => @concept.internal_name })

              assert plain.dig('applied_filters', 'place', 'resolved')
              assert_not plain.dig('applied_filters', 'place').key?('coverage')
            end
          end

          # Two places of one name in one tree: the filter unites them, so the count adds both up, and
          # only the warning and the paths tell the model which places that number covers.
          test 'search_contents and resolve_place warn when a place name stands for several places' do
            with_tags_as_geo_tree do
              ['Mcp Place Region A', 'Mcp Place Region B'].each do |region|
                build_concept(@concept_scheme, 'Mcp Place Twin', parent_concept: build_concept(@concept_scheme, region))
              end

              searched = call_tool_envelope('search_contents', { 'place' => 'Mcp Place Twin' })
              resolved = call_tool_envelope('resolve_place', { 'place' => 'Mcp Place Twin' })

              assert_equal ['Mcp Place Region A > Mcp Place Twin', 'Mcp Place Region B > Mcp Place Twin'], searched.dig('data', 'applied_filters', 'place', 'concepts').pluck('path').sort
              [searched, resolved].each do |envelope|
                warning = envelope['warnings'].to_a.find { |w| w.include?('Mcp Place Region A > Mcp Place Twin') }

                assert_includes warning.to_s, 'Mcp Place Region B > Mcp Place Twin'
              end
            end
          end

          test 'search_contents names an unresolvable place instead of silently reporting the unfiltered total' do
            # The actual trap: if the filter does not take effect, the hit count is the endpoint's
            # total -- to be read as "that many exist in <place>" without this hint. The same role as
            # unresolved_ids on the facets.
            with_tags_as_geo_tree do
              result = call_tool('search_contents', { 'place' => 'Nirgendwo' })
              place = result.dig('applied_filters', 'place')

              assert_not place['resolved']
              assert_equal 'Nirgendwo', place['unresolved_place']
              assert_equal call_tool('search_contents', {})['count'], result['count']
            end
          end

          # The place name comes from an LLM. In LIKE semantics '%' and '_' would be wildcards, a
          # place: "%" would have resolved to an arbitrary concept and the filter would have applied
          # to a different region than the one asked for -- visible only as a plausible hit count.
          test 'search_contents does not resolve a place given as a LIKE wildcard' do
            with_tags_as_geo_tree do
              result = call_tool('search_contents', { 'place' => '%' })

              assert_not result.dig('applied_filters', 'place', 'resolved')
              assert_equal '%', result.dig('applied_filters', 'place', 'unresolved_place')
            end
          end

          test 'resolve_place reports the resolved concept with its per-stage coverage' do
            with_tags_as_geo_tree do
              result = call_tool('resolve_place', { 'place' => @concept.internal_name })

              assert_equal [{ 'id' => @concept.id, 'concept_scheme' => @concept_scheme.name, 'path' => @concept.full_path.delete_prefix("#{@concept_scheme.name} > ") }], result['concepts']
              assert_equal 1, result.dig('coverage', 'classification')
              # stages says which stages can decide anything for THIS place at all.
              assert_equal DataCycleCore::Mcp::GeoScope::STAGES.map(&:to_s), result['stages'].pluck('stage')
            end
          end

          test 'resolve_place counts the stages of a place once within the cache lifetime' do
            with_tags_as_geo_tree do
              call_tool('resolve_place', { 'place' => @concept.internal_name })

              assert_no_queries_match(/SELECT COUNT\(\*\) FROM "things"/) do
                assert_equal 1, call_tool('resolve_place', { 'place' => @concept.internal_name }).dig('coverage', 'classification')
              end
            end
          end

          test 'resolve_place says when its stage counts were measured' do
            with_tags_as_geo_tree do
              measured_at = travel_to(10.minutes.ago.change(usec: 0)) do
                call_tool('resolve_place', { 'place' => @concept.internal_name })
                Time.current
              end

              assert_equal measured_at.iso8601, call_tool_envelope('resolve_place', { 'place' => @concept.internal_name })['measured_at']
            end
          end

          test 'resolve_place names the searched trees when a place cannot be resolved' do
            # Without the searched trees, "not found" is indistinguishable from "the wrong tree is
            # configured", and a client cannot sensibly correct the place name.
            with_tags_as_geo_tree do
              result = call_tool('resolve_place', { 'place' => 'Nirgendwo' })

              assert_not result['resolved']
              assert_equal [@concept_scheme.name], result['searched_concept_schemes']
              assert_predicate result['error'], :present?
            end
          end

          # The flag from features.yml has to take effect: without a check, :enabled: false was a
          # setting without consequence and the place filter kept applying.
          test 'a disabled geo scope feature makes place inert instead of filtering anyway' do
            stub_geo_scope_feature(resolution_trees: [@concept_scheme.name], enabled: false)

            result = call_tool('search_contents', { 'place' => @concept.internal_name })

            assert_not result.dig('applied_filters', 'place', 'resolved')
            assert_equal call_tool('search_contents', {})['count'], result['count']
          ensure
            reset_geo_scope_feature
          end

          # applied_filters.place.resolved states it already, but nested where a client that reads
          # only the envelope does not look -- and count is the unfiltered total, the same trap
          # unresolved_concept_ids warns about.
          test 'search_contents warns in the envelope when a place name resolves to nothing' do
            with_tags_as_geo_tree do
              envelope = call_tool_envelope('search_contents', { 'place' => 'Nirgendwo' })

              assert_not envelope.dig('data', 'applied_filters', 'place', 'resolved')
              assert_equal call_tool('search_contents', {})['count'], envelope.dig('data', 'count')
              assert_includes envelope['warnings'].to_a.join(' '), 'Nirgendwo'

              resolved = call_tool_envelope('search_contents', { 'place' => @concept.internal_name })

              assert_not resolved.key?('warnings'), "a resolved place must not warn, was: #{resolved['warnings'].inspect}"
            end
          end
        end
      end
    end
  end
end
