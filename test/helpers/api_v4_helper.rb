# frozen_string_literal: true

module DataCycleCore
  module ApiV4Helper
    # A forced api_linked user filter for the admin role that lets only POIs through as linked
    # contents: the image a tour links drops out of the tour's render.
    def self.poi_only_linked_user_filter
      {
        tmp_api_linked: {
          'segments' => [{ 'name' => 'DataCycleCore::Abilities::Segments::UsersByRole', 'parameters' => ['admin'] }],
          'force' => true,
          'scope' => ['api_linked'],
          'stored_filter' => [{ 'with_classification_aliases_and_treename' => { 'treeLabel' => 'Inhaltstypen', 'aliases' => ['POI'] } }]
        }
      }
    end

    # An endpoint finding the contents named +string+ through the search index, like the Test-POI of
    # DummyDataHelper's tour.
    def add_fulltext_filter(string)
      DataCycleCore::StoredFilter.create(
        name: 'fulltext',
        user_id: DataCycleCore::User.find_by(email: 'tester@datacycle.at').id,
        language: ['de'],
        parameters: [{
          'n' => 'Suchbegriff',
          't' => 'fulltext_search',
          'v' => string
        }],
        sort_parameters: [{
          'v' => string,
          'm' => 'fulltext_search',
          'o' => 'DESC'
        }],
        api: true
      )
    end

    def full_header_attributes
      ['@id', '@type', 'name']
    end

    def full_classification_header_attributes
      ['@id', '@type', 'dc:entityUrl', 'dc:order', 'skos:prefLabel', 'dct:description', 'skos:inScheme', 'skos:ancestors', 'skos:broader', 'skos:topConceptOf', 'dct:created', 'dct:updated', 'dct:deleted']
    end

    def full_header_data(thing, languages = 'de')
      full_header_attributes
        .zip([thing.id,
              thing.api_type,
              header_name(thing, languages)]).to_h
    end

    def header_name(thing, languages = 'de')
      language_arr = languages.split(',')
      return thing.title || thing.template_name if language_arr.size == 1

      language_arr.map! do |lang|
        I18n.with_locale(lang) do
          { '@language' => I18n.locale.to_s, '@value' => thing.title || thing.template_name }
        end
      end
    end

    def assert_compact_header(array)
      array.each do |hash|
        assert_equal(['@id', '@type'], hash.keys)
        assert_predicate(hash['@id'], :present?)
        assert_predicate(hash['@type'], :present?)
      end
    end

    def assert_compact_classification_header(array)
      array.each do |hash|
        assert_equal(['@id', '@type'], hash.keys)
        assert_predicate(hash['@id'], :present?)
        assert_predicate(hash['@type'], :present?)
      end
    end

    def assert_concept_attributes(concept)
      concept
        .keys
        .map { |key| full_classification_header_attributes.include?(key) }
        .inject(&:&)
    end
  end
end
