/**
 * The workflows tile (ai_cockpit/workflows.html.erb): its switches, and a reload every 30 seconds
 * while the page is visible, after the prototype's useWorkflowToggle and useWorkflows.
 *
 * A switch flips at once and asks AiCockpitController#switch_workflow. Switched, a toast offers to
 * undo it, and the tile reloads; the frame morphs its new answer in (refresh="morph"), so the focus
 * stays on the switch. A failure flips the switch back and says so in a toast.
 */
const RELOAD_INTERVAL = 30_000;
const UNDO_DURATION = 10_000;

/**
 * The switch asks for JSON, so that an expired session answers 401 and a permission taken away 403
 * rather than redirecting to a page, which fetch would follow to a 200.
 *
 * @param {Response} response
 * @returns {Promise<{versionId: string|null}|null>} null unless the workflow switched; versionId is
 *   the version a pause took offline, which switching the workflow back on publishes again
 */
export async function answerOf(response) {
	if (response.status !== 200) return null;

	const { version_id: versionId } = await response.json();
	return { versionId: versionId ?? null };
}

/**
 * @param {object} state
 * @param {boolean} state.visible
 * @param {boolean} state.loaded the frame holds an answer and does not load one
 * @param {boolean} state.switching
 * @param {boolean} state.starting a run button waits for its answer (workflow_runs.js)
 * @param {boolean} state.menuOpen a menu of the tile is open, which the morph would close
 * @returns {boolean}
 */
export function mayReload({ visible, loaded, switching, starting, menuOpen }) {
	return visible && loaded && !switching && !starting && !menuOpen;
}

/**
 * The order the cards keep while the page lives, as the prototype's ckSort keeps it: the first one
 * read stays as long as no card is new, so that a switch moves no card away under the pointer, and a
 * new card brings the order the server read along.
 *
 * @param {string[]|undefined} kept the order kept so far
 * @param {string[]} ids the cards' ids in the order the server read them
 * @returns {string[]} the order to show
 */
export function keepOrder(kept, ids) {
	if (!kept || ids.some((id) => !kept.includes(id))) return ids;

	return kept.filter((id) => ids.includes(id));
}

/**
 * @param {HTMLElement} frame the workflows tile's turbo-frame
 * @param {object} ui
 * @param {import("./toasts").default} ui.toasts
 * @param {HTMLTemplateElement} ui.texts carries the toasts' texts as data attributes
 * @param {{starting: () => boolean}} ui.runs what workflow_runs.js returns
 */
export default function initWorkflows(frame, { toasts, texts, runs }) {
	const switching = new Set();

	const reload = () => {
		if (
			mayReload({
				visible: document.visibilityState === "visible",
				loaded: frame.complete && !frame.hasAttribute("busy"),
				switching: switching.size > 0,
				starting: runs.starting(),
				menuOpen: !!frame.querySelector(
					'[aria-haspopup="menu"][aria-expanded="true"]',
				),
			})
		)
			frame.reload();
	};
	setInterval(reload, RELOAD_INTERVAL);
	document.addEventListener("visibilitychange", reload);

	// Each group's cards in the order they keep (keepOrder), ahead of its "Neuer Workflow", put so in
	// the answer before Turbo renders it: the morph then finds them in place and moves none, which
	// would take the focus from a switch or a run button and restart a card's animations.
	const orders = new Map();
	frame.addEventListener("turbo:before-frame-render", (event) => {
		const { newFrame } = event.detail;
		for (const grid of newFrame.querySelectorAll(
			"[data-ai-cockpit-workflow-grid]",
		)) {
			const cards = [...grid.querySelectorAll(":scope > article.ac-workflow")];
			const key = grid
				.closest("section[aria-labelledby]")
				?.getAttribute("aria-labelledby");
			const order = keepOrder(
				orders.get(key),
				cards.map((card) => card.id),
			);
			orders.set(key, order);

			const byId = new Map(cards.map((card) => [card.id, card]));
			const end = grid.querySelector(":scope > :not(article)");
			for (const id of order) grid.insertBefore(byId.get(id), end);
		}
	});

	frame.addEventListener("click", (event) => {
		const button = event.target.closest("[data-ai-cockpit-switch]");
		if (!button) return;

		const { aiCockpitSwitch: url, switchedOn, switchedOff } = button.dataset;
		switchWorkflow(
			{ id: button.id, url, switchedOn, switchedOff },
			button.getAttribute("aria-checked") !== "true",
		);
	});

	/**
	 * @param {object} target the switch as its button had it, as the reload after a pause may leave
	 *   the card out of the tile's first ones, while "Rückgängig" still switches it
	 * @param {string} target.id the switch's id, which survives the frame's reload
	 * @param {string} target.url
	 * @param {string} target.switchedOn
	 * @param {string} target.switchedOff
	 * @param {boolean} active
	 * @param {string|null} [versionId] the version a pause took offline, which "Rückgängig" sends back
	 */
	async function switchWorkflow(target, active, versionId = null) {
		const { id, url, switchedOn, switchedOff } = target;
		if (switching.has(id)) return;

		const button = document.getElementById(id);
		const focusTarget = () => document.getElementById(id);
		switching.add(id);
		button?.setAttribute("aria-checked", String(active));
		button?.setAttribute("aria-disabled", "true");

		const answer = await fetch(url, {
			method: "PATCH",
			headers: {
				Accept: "application/json",
				"Content-Type": "application/json",
				"X-CSRF-Token":
					document.querySelector('meta[name="csrf-token"]')?.content ?? "",
			},
			body: JSON.stringify({ active, version_id: versionId }),
		})
			.then(answerOf)
			.catch(() => null);

		switching.delete(id);
		const current = document.getElementById(id) ?? button;
		current?.removeAttribute("aria-disabled");

		if (!answer) {
			current?.setAttribute("aria-checked", String(!active));
			toasts.show({
				title: texts.dataset.switchFailed,
				variant: "error",
				focusTarget,
			});
			return;
		}

		toasts.show({
			title: active ? switchedOn : switchedOff,
			action: {
				label: texts.dataset.undo,
				run: () => switchWorkflow(target, !active, answer.versionId),
			},
			duration: UNDO_DURATION,
			focusTarget,
		});
		frame.reload();
	}
}
