# frozen_string_literal: true

module DataCycleCore
  # A page that lists contents in a grid or list leaves them to search_results_loader.js
  # (FilterConcern#defer_results), and its count to result_count.js; both request them once the
  # page is there. Read the page before either: the response is theirs after.
  module SearchResultsHelper
    # Loads the results the page last requested left to its loader, as that loader does.
    #
    # @return [Nokogiri::HTML5::DocumentFragment] the content of the results section
    def deferred_results
      loader = css_select('#search-results > .search-results-loader').first

      assert loader, 'the page leaves its results to the loader'

      post_page_search(JSON.parse(loader['data-additional-form-parameters']))
      Nokogiri::HTML5.fragment(response.parsed_body['html'])
    end

    # Loads the count the page last requested left to ResultCount, as ResultCount does.
    #
    # @return [String] the count as it reads, e.g. "2 Inhalte"
    def deferred_count
      count = css_select('#search-form .result-count').first

      assert count, 'the page leaves its count to ResultCount'

      post_page_search(JSON.parse(count['data-additional-form-parameters']).merge('count_only' => 'true'))
      Nokogiri::HTML5.fragment(response.parsed_body['html']).text.squish
    end

    private

    # Posts the page's search as search_form_helpers.js#searchFormData builds it, with +extra+ and the
    # stored filter the page was rendered from, as JSON to the form's action.
    def post_page_search(extra)
      form = css_select('#search-form').first
      params = search_form_params(form)
        .merge('reset' => form['data-reset'])
        .merge(extra)
        .merge('stored_filter' => form['data-endpoint-id'].presence, 'format' => 'json')
        .compact
      post form['action'], params:, xhr: true

      assert_response :success
    end

    # The form's fields as a browser submits them, nested as Rack parses them.
    def search_form_params(form)
      pairs = form
        .css('input[name], select[name], textarea[name]')
        .reject { |field| field.key?('disabled') }
        .flat_map { |field| submitted_values(field) }

      Rack::Utils.parse_nested_query(URI.encode_www_form(pairs))
    end

    def submitted_values(field)
      case field.name
      when 'select' then submitted_options(field).map { |option| [field['name'], option['value'] || option.text] }
      when 'textarea' then [[field['name'], field.text]]
      else submitted_input(field)
      end
    end

    def submitted_options(select)
      options = select.css('option')
      selected = options.select { |option| option.key?('selected') }
      return selected if selected.present? || select.key?('multiple')

      options.first(1)
    end

    def submitted_input(input)
      return [] if ['submit', 'button', 'image', 'reset', 'file'].include?(input['type'])

      checkable = ['checkbox', 'radio'].include?(input['type'])
      return [] if checkable && !input.key?('checked')

      [[input['name'], input['value'] || (checkable ? 'on' : '')]]
    end
  end
end
