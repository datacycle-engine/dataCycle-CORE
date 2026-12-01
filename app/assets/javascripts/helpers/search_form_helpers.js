import { parseDataAttribute } from "./dom_element_helpers";
import { changedClassConfig } from "./observer_helpers";

// DashboardFilter stores the search the page was rendered with in data-initial-form-data.
// DataCycle#registerAddCallback adds this class to the form in the same task that constructs
// DashboardFilter for it, so code that sees the class runs after the search is stored.
const SEARCH_FORM_READY_CLASS = "dcjs-dashboard-filter";

// The page's search as a request body for the form's action: results, counts and tree nodes
// loaded after the page have to ask for the search the page was rendered with, not for what the
// user has changed in the form since. A page that opened as a reset (data-reset) applied the user
// filters of the `*_reset` scopes, which neither the form nor the stored filter holds.
export function searchFormData(form) {
	const formData = new FormData();

	for (const [key, value] of parseDataAttribute(form.dataset.initialFormData) ||
		[])
		formData.append(key, value);
	if (form.dataset.reset) formData.set("reset", form.dataset.reset);

	return formData;
}

export function onSearchFormReady(form, callback) {
	if (form.classList.contains(SEARCH_FORM_READY_CLASS)) return callback();

	const observer = new MutationObserver((mutations) => {
		const becameReady = mutations.some(
			(mutation) =>
				mutation.target.classList.contains(SEARCH_FORM_READY_CLASS) &&
				!mutation.oldValue?.includes(SEARCH_FORM_READY_CLASS),
		);
		if (!becameReady) return;

		observer.disconnect();
		callback();
	});

	observer.observe(form, changedClassConfig);
}
