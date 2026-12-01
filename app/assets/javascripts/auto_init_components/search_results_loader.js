import { scrollToVisitedThing } from "../components/dashboard_content_link";
import CalloutHelpers from "../helpers/callout_helpers";
import { parseDataAttribute } from "../helpers/dom_element_helpers";
import {
	onSearchFormReady,
	searchFormData,
} from "../helpers/search_form_helpers";

// The grid or list a page leaves out of its HTML (FilterConcern#defer_results): posts the page's
// search to the form's action and replaces the loader with the answer. It asks the way the result
// count does, with the stored filter the page was rendered from, so that count and tiles agree.
export default class SearchResultsLoader {
	static selector = ".search-results-loader";
	static className = "dcjs-search-results-loader";

	constructor(element) {
		this.loader = element;
		this.form = document.getElementById("search-form");
		this.additionalFormParams =
			parseDataAttribute(this.loader.dataset.additionalFormParameters) || {};

		if (this.form?.action)
			onSearchFormReady(this.form, this.loadResults.bind(this));
	}
	loadResults() {
		const formData = searchFormData(this.form);
		for (const [key, value] of Object.entries(this.additionalFormParams))
			formData.set(key, value);
		if (this.form.dataset.endpointId)
			formData.set("stored_filter", this.form.dataset.endpointId);

		DataCycle.httpRequest(this.form.action, { method: "POST", body: formData })
			.then(this.insertResults.bind(this))
			.catch(this.renderLoadError.bind(this));
	}
	insertResults(data) {
		this.loader.outerHTML = data.html;

		scrollToVisitedThing();
	}
	renderLoadError() {
		this.loader.remove();

		I18n.t("frontend.load_error").then((text) =>
			CalloutHelpers.show(text, "alert"),
		);
	}
}
