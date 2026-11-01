# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  module Mcp
    class ConceptSchemeMetricsTest < DataCycleCore::TestCases::ActiveSupportTestCase
      # A content reaching a tree only through a hidden mapping carries none of its concepts on any
      # read path -- facet_values counts its concepts without it, so the tree's count must as well.
      test 'a content reaching a tree only through a hidden mapping does not count for it' do
        source = DataCycleCore::ConceptScheme.create!(name: "McpMetricsSource_#{SecureRandom.hex(4)}")
        target = DataCycleCore::ConceptScheme.create!(name: "McpMetricsTarget_#{SecureRandom.hex(4)}")
        source_concept = source.create_concept('SRC')
        DataCycleCore::ConceptLink.create!(parent: target.create_concept('TT'), child: source_concept, link_type: DataCycleCore::ConceptLink::LINK_TYPE_RELATED)
        content = create_content('POI', { name: 'McpMetricsProbe', universal_classifications: [source_concept.id] })
        perform_enqueued_jobs { target.update!(hidden_mappings: true) }

        metrics = DataCycleCore::Mcp::ConceptSchemeMetrics.new(
          scheme_ids: [source.id, target.id],
          base_query: DataCycleCore::Filter::Search.new(locale: ['de']).where(id: content.id)
        )

        assert_equal 1, metrics.for(source.id)[:thing_count]
        assert_equal 0, metrics.for(target.id)[:thing_count]
      end
    end
  end
end
