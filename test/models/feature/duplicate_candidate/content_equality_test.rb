# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # Feature::Content::DuplicateCandidate is prepended to every content while the feature is
  # enabled, so it must leave Thing#== to ActiveRecord: the same record, not the same rank (#53576).
  class DuplicateCandidateContentEqualityTest < DataCycleCore::TestCases::ActiveSupportTestCase
    before(:all) do
      @article = create_content('Artikel', { name: 'Artikel A' })
      @other_article = create_content('Artikel', { name: 'Artikel B' })
      @place = create_content('Örtlichkeit', { name: 'Örtlichkeit' })
    end

    setup do
      assert_predicate DataCycleCore::Feature::DuplicateCandidate, :enabled?
    end

    test 'two contents are equal only when they are the same record' do
      assert_equal @article, DataCycleCore::Thing.find(@article.id)
      assert_not_equal @article, @other_article
      assert_not_equal @article, @place
    end

    test 'a content is not equal to nil or to another object' do
      assert_not_equal @article, nil
      assert_not_equal @article, 'Artikel A'
    end

    test 'array lookups find only the content itself' do
      contents = [@article, @other_article]

      assert_equal 1, contents.index(@other_article)
      assert_not_includes [@article], @other_article

      contents.delete(@other_article)

      assert_equal [@article.id], contents.map(&:id)
    end
  end
end
