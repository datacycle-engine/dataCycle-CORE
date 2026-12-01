import DashboardPagination from "./dashboard_pagination";
import { searchFormData } from "../helpers/search_form_helpers";

class DashboardTreeLoader extends DashboardPagination {
	constructor(element) {
		super(element);

		this.paginationContainer = this.paginationElement.closest(
			".tree-link-container",
		);
		this.locationArray = location.hash.substr(1).split("+").filter(Boolean);
		this.innerItem = this.paginationElement.closest(".inner-item");

		this.openByLocationHash();
	}
	openByLocationHash() {
		if (
			this.locationArray.length &&
			this.locationArray.includes(this.paginationContainer.id)
		)
			window.requestAnimationFrame(() => this.paginationElement.click());
	}
	loadPage(event) {
		event.preventDefault();
		event.stopPropagation();

		if (this.paginationElement.classList.contains("loaded"))
			return this.innerItem.classList.toggle("open");
		if (!this.form || !this.url) return;

		DataCycle.disableElement(this.paginationElement);
		this.paginationElement.classList.add("loading");

		this.loadPageContent(searchFormData(this.form));
	}
	insertNewData(_page, data) {
		DataCycle.enableElement(this.paginationElement);
		this.paginationElement.classList.remove("loading");
		this.paginationElement.classList.add("loaded");
		this.innerItem.classList.toggle("open");

		this.paginationContainer.insertAdjacentHTML("beforeend", data.html);
	}
}

export default DashboardTreeLoader;
