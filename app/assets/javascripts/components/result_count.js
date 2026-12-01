import DomElementHelper from "../helpers/dom_element_helpers";
import {
	onSearchFormReady,
	searchFormData,
} from "../helpers/search_form_helpers";

class ResultCount {
	constructor(element) {
		this.countContainer = element;
		this.form = document.getElementById("search-form");
		this.url = this.form?.action;
		this.additionalFormParams =
			DomElementHelper.parseDataAttribute(
				this.countContainer.dataset.additionalFormParameters,
			) || {};

		this.setup();
	}
	setup() {
		if (!(this.form && this.url)) return;

		onSearchFormReady(this.form, this.loadCount.bind(this));

		this.countContainerObserver = new MutationObserver(() => {
			if (
				this.countContainer.innerHTML.trim() === "" &&
				!this.countContainer.classList.contains("loading")
			) {
				this.loadCount();
			}
		});

		this.countContainerObserver.observe(this.countContainer, {
			childList: true,
			characterData: true,
			subtree: true,
		});
	}
	loadCount() {
		this.countContainer.classList.add("loading");
		this.countContainer.innerHTML = "";

		const formData = searchFormData(this.form);
		for (const [key, value] of Object.entries(this.additionalFormParams))
			formData.set(key, value);
		formData.set("count_only", true);
		if (this.form.dataset.endpointId)
			formData.set("stored_filter", this.form.dataset.endpointId);

		DataCycle.httpRequest(this.url, {
			method: "POST",
			body: formData,
		})
			.then((data) => {
				this.countContainer.insertAdjacentHTML("beforeend", data.html);
				this.countContainer.classList.remove("loading");
			})
			.catch(() => {
				console.warn("could not load count");
			});
	}
}

export default ResultCount;
