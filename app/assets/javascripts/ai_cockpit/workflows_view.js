/**
 * Tiles or a list for the workflows (ai_cockpit/_workflows_actions.html.erb). The choice sits on
 * <html> as data-ac-workflows-view, which the layout sets from localStorage before the page paints,
 * and the buttons follow it in each answer of the tile's frame before Turbo renders it, so that they
 * never show the server's default. A change moves each card to its new place as a View Transition,
 * unless the browser has none or the user asks for reduced motion.
 */
const VIEWS = ["tiles", "list"];

/**
 * @param {string|null|undefined} stored what localStorage or <html> holds
 * @returns {"tiles"|"list"} tiles for anything else
 */
export function viewOf(stored) {
	return VIEWS.includes(stored) ? stored : "tiles";
}

/**
 * @param {HTMLElement|null} frame the workflows tile's turbo-frame
 */
export default function initWorkflowsView(frame) {
	if (!frame) return;

	const root = document.documentElement;
	const sync = (within = frame) => {
		const view = viewOf(root.dataset.acWorkflowsView);
		for (const button of within.querySelectorAll(
			"[data-ai-cockpit-workflows-view] [data-view]",
		))
			button.setAttribute("aria-pressed", String(button.dataset.view === view));
	};

	const show = (view) => {
		if (view === "list") root.dataset.acWorkflowsView = view;
		else delete root.dataset.acWorkflowsView;
		sync();
	};

	const choose = (view, storageKey) => {
		try {
			localStorage.setItem(storageKey, view);
		} catch {}

		const still = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
		if (!document.startViewTransition || still) {
			show(view);
			return;
		}

		const cards = [...frame.querySelectorAll("article.ac-workflow")];
		for (const card of cards) card.style.viewTransitionName = card.id;
		document
			.startViewTransition(() => show(view))
			.finished.finally(() => {
				for (const card of cards) card.style.viewTransitionName = "";
			});
	};

	frame.addEventListener("click", (event) => {
		const button = event.target.closest(
			"[data-ai-cockpit-workflows-view] [data-view]",
		);
		if (!button) return;

		const group = button.closest("[data-ai-cockpit-workflows-view]");
		choose(button.dataset.view, group.dataset.aiCockpitWorkflowsView);
	});
	frame.addEventListener("turbo:before-frame-render", (event) =>
		sync(event.detail.newFrame),
	);
	sync();
}
