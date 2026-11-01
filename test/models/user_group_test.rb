# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Redmine #52127: the relation UserGroup defines for each user_group_classification attribute key
  # (output_channels in the dummy app) matches only concepts of that key's concept scheme, also when
  # a UserGroup query joins or eager loads it.
  class UserGroupTest < DataCycleCore::TestCases::ActiveSupportTestCase
    setup do
      tree_label = DataCycleCore::Feature::UserGroupClassification.attribute_relations.dig('output_channels', 'tree_label')
      @output_channel = DataCycleCore::Concept.for_tree(tree_label).find_by!(internal_name: 'Web')
      other_concept = DataCycleCore::ConceptScheme.create!(name: 'UserGroupTest Other').create_concept('Other')

      @groups = {
        target: [@output_channel],
        other: [other_concept],
        mixed: [@output_channel, other_concept],
        empty: []
      }.to_h { |name, concepts| [name, DataCycleCore::UserGroup.create!(name: "UserGroupTest #{name}", concepts:)] }
    end

    test 'joining the relation keeps only the groups with a concept of its concept scheme' do
      assert_equal(ids(:target, :mixed), user_groups.joins(:output_channels).distinct.pluck(:id).sort)
    end

    test 'eager loading the relation keeps every group, each with only the concepts of its concept scheme' do
      loaded = user_groups.eager_load(:output_channels).index_by(&:id)

      assert_equal(ids(:target, :other, :mixed, :empty), loaded.keys.sort)
      assert_equal([@output_channel.id], loaded[@groups[:mixed].id].output_channels.map(&:id))
      assert_empty(loaded[@groups[:other].id].output_channels)
    end

    private

    def user_groups
      DataCycleCore::UserGroup.where(id: @groups.values.map(&:id))
    end

    def ids(*names)
      @groups.values_at(*names).map(&:id).sort
    end
  end
end
