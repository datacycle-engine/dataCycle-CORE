import { element } from "../helpers/compliance_review_dom.js";

// The tabs of a compliancePixie review in Foundation's tabs markup (.tabs, .tabs-title,
// .tabs-content, .tabs-panel), so they look like dataCycle's other tabs, and as WAI-ARIA tabs: a
// click or an arrow key selects a tab, Home/End the first and the last, and only the active tab
// is in the tab order. The review is built after Foundation initialised the page, so these
// classes are switched here rather than by Foundation's Tabs plugin.
export default class ComplianceReviewTabs {
	constructor(id, { labels, signal, onShow }) {
		this.id = id;
		this.labels = labels;
		this.signal = signal;
		this.onShow = onShow;
		this.titles = {};
		this.buttons = {};
		this.panels = {};
	}

	list() {
		const list = element("ul", {
			className: "tabs",
			attributes: { role: "tablist" },
		});

		for (const [name, label] of Object.entries(this.labels)) {
			const button = element("a", {
				text: label,
				attributes: {
					href: `#${this.id}-panel-${name}`,
					role: "tab",
					id: `${this.id}-tab-${name}`,
					"aria-controls": `${this.id}-panel-${name}`,
				},
			});
			button.addEventListener(
				"click",
				(event) => {
					event.preventDefault();
					this.show(name);
				},
				{ signal: this.signal },
			);
			this.buttons[name] = button;
			this.titles[name] = element(
				"li",
				{ className: "tabs-title", attributes: { role: "presentation" } },
				[button],
			);
			list.append(this.titles[name]);
		}
		list.addEventListener("keydown", (event) => this.move(event), {
			signal: this.signal,
		});

		return list;
	}

	// @param panels [Array<HTMLElement>] the panels built by #panel
	content(panels) {
		return element("div", { className: "tabs-content" }, panels);
	}

	panel(name, children) {
		this.panels[name] = element(
			"div",
			{
				className: `tabs-panel compliance-review-panel compliance-review-${name}`,
				attributes: {
					role: "tabpanel",
					id: `${this.id}-panel-${name}`,
					"aria-labelledby": `${this.id}-tab-${name}`,
				},
			},
			children,
		);
		return this.panels[name];
	}

	show(name) {
		this.active = name;
		for (const [tab, button] of Object.entries(this.buttons)) {
			const active = tab === name;
			button.setAttribute("aria-selected", String(active));
			button.tabIndex = active ? 0 : -1;
			this.titles[tab].classList.toggle("is-active", active);
			this.panels[tab].classList.toggle("is-active", active);
			this.panels[tab].hidden = !active;
		}
		this.onShow?.(name);
	}

	move(event) {
		const names = Object.keys(this.buttons);
		const current = names.indexOf(this.active);
		const target = {
			ArrowRight: (current + 1) % names.length,
			ArrowLeft: (current - 1 + names.length) % names.length,
			Home: 0,
			End: names.length - 1,
		}[event.key];
		if (target === undefined) return;

		event.preventDefault();
		this.show(names[target]);
		this.buttons[names[target]].focus();
	}
}
