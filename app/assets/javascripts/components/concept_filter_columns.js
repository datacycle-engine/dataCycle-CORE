// The columns of a concept filter dropdown on the dashboard. A click on a concept's chevron opens the
// column of its children beside its own and closes the columns opened from its column before; a
// second click closes them. Moving the pointer over the columns changes nothing. Every concept with a
// checked concept below it is marked, so a checked concept deep in the tree is found from the first
// column.
const BOTTOM_GAP = 48;
const MIN_COLUMN_HEIGHT = 240;

class ConceptFilterColumns {
	constructor(element) {
		this.element = element;

		this.setup();
	}
	setup() {
		this.element.addEventListener("click", this.toggleColumn.bind(this));
		this.element.addEventListener(
			"change",
			this.markAncestorsOfChecked.bind(this),
		);
		$(this.element)
			.closest(".clickable-menu > li")
			.on("dc:clickableMenu:show", this.reset.bind(this));

		this.markAncestorsOfChecked();
	}
	markAncestorsOfChecked() {
		const ancestors = new Set();

		for (const checkbox of this.element.querySelectorAll("input:checked")) {
			let item = this.parentItem(checkbox.closest("li"));

			while (item && !ancestors.has(item)) {
				ancestors.add(item);
				item = this.parentItem(item);
			}
		}

		for (const item of this.element.querySelectorAll(
			"li.has-checked-descendants",
		))
			item.classList.remove("has-checked-descendants");
		for (const item of ancestors) item.classList.add("has-checked-descendants");
	}
	// The concept whose chevron opens the column holding the item, null for a root.
	parentItem(item) {
		const parentId = item.parentElement.dataset.parentConceptId;
		if (!parentId) return null;

		return this.element.querySelector(
			`:scope > ul > li[data-concept-id="${parentId}"]`,
		);
	}
	toggleColumn(event) {
		const toggle = event.target.closest(".concept-filter-column-toggle");
		if (!toggle) return;

		const item = toggle.parentElement;
		const wasOpen = item.classList.contains("open");

		this.closeColumnsAfter(item.parentElement);
		if (!wasOpen) this.openChildColumn(item);
	}
	openChildColumn(item) {
		const childColumn = this.element.querySelector(
			`:scope > [data-parent-concept-id="${item.dataset.conceptId}"]`,
		);

		this.markOpen(item, true);
		childColumn.classList.add("open");
		this.revealColumn(childColumn);
	}
	closeColumnsAfter(column) {
		const openColumns = Array.from(
			this.element.querySelectorAll(":scope > ul.open"),
		);
		const closingColumns = openColumns.slice(openColumns.indexOf(column) + 1);

		for (const closingColumn of [column, ...closingColumns]) {
			const openItem = closingColumn.querySelector(":scope > li.open");
			if (openItem) this.markOpen(openItem, false);
		}
		for (const closingColumn of closingColumns)
			closingColumn.classList.remove("open");
	}
	markOpen(item, open) {
		item.classList.toggle("open", open);
		item
			.querySelector(":scope > .concept-filter-column-toggle")
			.setAttribute("aria-expanded", open);
	}
	// Scrolls the row just as far as it takes to show the whole column.
	revealColumn(column) {
		const row = this.element.getBoundingClientRect();
		const { left, right } = column.getBoundingClientRect();
		const padding = Number.parseFloat(
			getComputedStyle(this.element).paddingLeft,
		);
		const hiddenLeft = row.left + padding - left;
		const hiddenRight = right + padding - row.right;

		if (hiddenLeft > 0)
			this.element.scrollBy({ left: -hiddenLeft, behavior: "smooth" });
		else if (hiddenRight > 0)
			this.element.scrollBy({ left: hiddenRight, behavior: "smooth" });
	}
	reset() {
		this.closeColumnsAfter(this.element.firstElementChild);
		this.element.scrollLeft = 0;
		this.fitColumnsToViewport();
	}
	fitColumnsToViewport() {
		const columnsTop =
			this.element.firstElementChild.getBoundingClientRect().top;
		const height = Math.max(
			window.innerHeight - columnsTop - BOTTOM_GAP,
			MIN_COLUMN_HEIGHT,
		);

		this.element.style.setProperty(
			"--dc-concept-filter-column-max-height",
			`${height}px`,
		);
	}
}

export default ConceptFilterColumns;
