# frozen_string_literal: true

require 'test_helper'

module DataCycleCore
  # A stored filter nested in another one ("Inhalte aus Sammlungen/gespeicherten Suchen", a union of filter
  # branches, or a union in the API's filter parameter) is evaluated in the outer query's language, as if it
  # were called directly in it. Matched in every language, a nested condition on a translated value matched
  # another language's translation: in Redmine #52660 the German website search of lenk-simmental.ch dropped
  # a page because its English placeholder title contained "Test", which the nested title condition
  # "Titel enthält nicht 'Test'" excludes.
  #
  # Called without a language, a nested filter keeps matching in every language: permissions, linked
  # contents and exports rely on that.
  class NestedStoredFilterLocaleTest < DataCycleCore::TestCases::ActiveSupportTestCase
    ENGLISH_TERM = { 'c' => 'a', 'n' => 'Suchbegriff', 't' => 'fulltext_search', 'v' => 'Lakeside' }.freeze
    TITLE_WITHOUT_TERM = { 'c' => 'a', 'm' => 'u', 'n' => 'translated_name', 'q' => 'string', 't' => 'advanced_attributes', 'v' => { 'text' => 'Lakeside' } }.freeze

    before(:all) do
      @poi = create_content('POI', { 'name' => 'Seehütte am Lenkersee' })
      I18n.with_locale(:en) { update_content(@poi, { 'name' => 'Lakeside cabin' }) }
      @english_term = create_filter(ENGLISH_TERM)
      @title_without_term = create_filter(TITLE_WITHOUT_TERM)
    end

    test 'called directly, the filters to nest match per language' do
      assert(found?([ENGLISH_TERM], 'en'))
      assert_not(found?([ENGLISH_TERM], 'de'))
      assert(found?([TITLE_WITHOUT_TERM], 'de'))
      assert_not(found?([TITLE_WITHOUT_TERM], 'en'))
    end

    test 'a filter that includes another one finds a content only in the languages that meet its conditions' do
      assert(found?([include_filter(@english_term)], 'en'))
      assert_not(found?([include_filter(@english_term)], 'de'))
    end

    test 'a nested title condition drops a content only in the languages whose title matches' do
      assert(found?([include_filter(@title_without_term)], 'de'))
      assert_not(found?([include_filter(@title_without_term)], 'en'))
    end

    test 'a filter that excludes another one excludes a content only in the languages that meet its conditions' do
      parameters = [{ 'c' => 'a', 'm' => 'e', 'n' => 'Inhalte', 't' => 'union_filter_ids', 'v' => [@english_term.id] }]

      assert_not(found?(parameters, 'en'))
      assert(found?(parameters, 'de'))
    end

    test 'a union of filter branches evaluates each branch in the language of the filter' do
      parameters = [{ 't' => 'union', 'n' => 'union', 'v' => [[ENGLISH_TERM]] }]

      assert(found?(parameters, 'en'))
      assert_not(found?(parameters, 'de'))
    end

    test 'nested on its own, without a language, a filter matches in every language' do
      assert(@english_term.things_nested.exists?(id: @poi.id))
      assert_includes(@english_term.thing_ids_nested, @poi.id)
    end

    private

    # @param parameter [Hash] the filter's only parameter
    # @return [DataCycleCore::StoredFilter]
    def create_filter(parameter)
      DataCycleCore::StoredFilter.create!(
        name: parameter['n'],
        user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id,
        language: ['de'],
        parameters: [parameter]
      )
    end

    # @param filter [DataCycleCore::StoredFilter] the filter to nest
    # @return [Hash] the parameter "Inhalte aus Sammlungen/gespeicherten Suchen: hat" for +filter+
    def include_filter(filter)
      { 'c' => 'a', 'm' => 'i', 'n' => 'Inhalte', 't' => 'union_filter_ids', 'v' => [filter.id] }
    end

    # @param parameters [Array<Hash>] the filter parameters
    # @param language [String] the language the filter is applied in, as an API request with ?language= does
    # @return [Boolean] whether the filter returns the POI
    def found?(parameters, language)
      DataCycleCore::StoredFilter.new(language: [language], parameters:).apply(skip_ordering: true).query.exists?(id: @poi.id)
    end
  end
end
