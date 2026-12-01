/**
 * The run buttons of the workflows tile (ai_cockpit/_workflow_run.html.erb), after the prototype's
 * useWorkflowRun. A click asks AiCockpitController#run_workflow to start the workflow, and the tile
 * reloads to show it running. The answer names where to ask for the run's status, half a second
 * after the start, then every 3 seconds for 2 minutes and every 15 seconds after, until the run
 * ends: a toast says how, and the tile reloads once more. The questions pause while the page is
 * hidden, as the tile's reload does (workflows.js), and end for a run that waits on a Wait node or a
 * form, maybe for days: the tile's reload shows how that one goes on.
 *
 * The answers carry a link into n8n only for whoever opens the workflow there, never for a member's
 * shared workflow.
 */
const POLL_FIRST = 500;
const POLL_FAST = 3_000;
const POLL_SLOW = 15_000;
const FAST_WINDOW = 120_000;
const SUCCESS_DURATION = 6_000;

/**
 * @param {number} status the answer's HTTP status, 0 without an answer
 * @returns {"started"|"running"|"failed"} running for a workflow that runs already
 */
export function startOutcome(status) {
	if (status === 202) return "started";
	if (status === 409) return "running";
	return "failed";
}

/**
 * The link of the toast at a run's end: the result the run left (AiCockpitWorkflows::Card.result_from),
 * as the demo offers "Entwurf öffnen", or else the run's log for whoever opens it in n8n.
 *
 * @param {{ log_url?: string|null, result_url?: string, result_label?: string }} answer the run's status
 * @param {string} logLabel the text of a link to the log
 * @returns {{ label: string, href: string } | null}
 */
export function endLink(
	{ log_url: logUrl, result_url: resultUrl, result_label: resultLabel },
	logLabel,
) {
	if (resultUrl) return { label: resultLabel, href: resultUrl };
	return logUrl ? { label: logLabel, href: logUrl } : null;
}

/**
 * A workflow that ends within milliseconds has ended before the tile's reload after the start shows
 * it, so the first question comes soon: asked after 3 seconds, the card would say "Erfolgreich"
 * that long before the toast does.
 *
 * @param {number} elapsed milliseconds since the run started, 0 before the first question
 * @returns {number} milliseconds until the next question for its status
 */
export function pollDelay(elapsed) {
	if (elapsed === 0) return POLL_FIRST;
	return elapsed < FAST_WINDOW ? POLL_FAST : POLL_SLOW;
}

/**
 * @param {string|undefined} status as AiCockpitController#workflow_execution answers it
 * @returns {boolean}
 */
export function ended(status) {
	return ["success", "error", "canceled"].includes(status);
}

/**
 * n8n not answering for a while (502) or the network (0) does not end the questions for a run's
 * status; an execution n8n no longer shows (404), an expired session (401) or a run that has ended
 * or waits does.
 *
 * @param {number} status the answer's HTTP status
 * @param {string} [runStatus] the run's, as AiCockpitController#workflow_execution answers it
 * @returns {boolean}
 */
export function askAgain(status, runStatus) {
	if (status === 200) return !ended(runStatus) && runStatus !== "waiting";
	return [0, 502].includes(status);
}

/**
 * Asks for JSON, so that an expired session answers 401 rather than redirecting to a page.
 *
 * @returns {Promise<{status: number, body: object|null}>} status 0 without an answer
 */
async function request(url, method) {
	try {
		const response = await fetch(url, {
			method,
			headers: {
				Accept: "application/json",
				"X-CSRF-Token":
					document.querySelector('meta[name="csrf-token"]')?.content ?? "",
			},
		});
		return {
			status: response.status,
			body: response.ok ? await response.json() : null,
		};
	} catch {
		return { status: 0, body: null };
	}
}

/**
 * @param {HTMLElement} frame the workflows tile's turbo-frame
 * @param {object} ui
 * @param {import("./toasts").default} ui.toasts
 * @param {HTMLTemplateElement} ui.texts carries the links' labels as data attributes
 * @returns {{starting: () => boolean}} whether a start waits for its answer, which a reload of the
 *   tile would undo
 */
export default function initWorkflowRuns(frame, { toasts, texts }) {
	const starting = new Set();

	frame.addEventListener("click", (event) => {
		const button = event.target.closest("[data-ai-cockpit-run]");
		if (button) run(button);
	});

	/**
	 * @param {HTMLButtonElement} button
	 */
	async function run(button) {
		const { id } = button;
		if (button.getAttribute("aria-disabled") === "true" || starting.has(id))
			return;

		// the card may be gone by the time the run ends, its texts not
		const card = { ...button.dataset };
		const focusTarget = () => document.getElementById(id);
		const idleLabel = setStarting(button, card.starting);
		starting.add(id);

		const { status, body } = await request(card.aiCockpitRun, "POST");
		starting.delete(id);
		const outcome = startOutcome(status);

		if (outcome !== "started") {
			// a switch may have reloaded the tile meanwhile
			setStarting(focusTarget() ?? button, null, idleLabel);
			toasts.show({
				title: outcome === "running" ? card.toastRunning : card.toastFailed,
				variant: "error",
				focusTarget,
			});
			if (outcome === "running") frame.reload();
			return;
		}

		toasts.show({
			title: card.toastStarted,
			icon: "play",
			link: body.log_url && { label: texts.dataset.live, href: body.log_url },
			duration: SUCCESS_DURATION,
			focusTarget,
		});
		frame.reload();
		follow(body.poll_url, card, focusTarget);
	}

	/**
	 * @param {HTMLButtonElement} button
	 * @param {string|null} label while it starts, null once it no longer does
	 * @param {string} [idleLabel] what it says once it no longer starts
	 * @returns {string} what it said before
	 */
	function setStarting(button, label, idleLabel) {
		const on = label !== null;
		const text = button.querySelector("[data-ai-cockpit-run-label]");
		const before = text.textContent;
		text.textContent = on ? label : idleLabel;
		button.classList.toggle("ac-run--starting", on);
		for (const attribute of ["aria-disabled", "aria-busy"])
			if (on) button.setAttribute(attribute, "true");
			else button.removeAttribute(attribute);
		return before;
	}

	/**
	 * Asks for the run's status until it ends, or until asking again makes no sense (askAgain), and
	 * once the page shows again while it is hidden.
	 */
	function follow(url, card, focusTarget) {
		const startedAt = Date.now();
		const ask = async () => {
			if (document.visibilityState !== "visible") {
				document.addEventListener("visibilitychange", ask, { once: true });
				return;
			}
			const { status, body } = await request(url, "GET");
			if (status === 200 && ended(body.status)) {
				announceEnd(body, card, focusTarget);
				frame.reload();
			} else if (askAgain(status, body?.status)) {
				setTimeout(ask, pollDelay(Date.now() - startedAt));
			}
		};
		setTimeout(ask, pollDelay(0));
	}

	function announceEnd(body, card, focusTarget) {
		const { status } = body;
		const link = endLink(body, texts.dataset.log);
		if (status === "success")
			toasts.show({
				title: card.toastSuccess,
				icon: "check",
				link,
				duration: SUCCESS_DURATION,
				focusTarget,
			});
		else
			toasts.show({
				title: status === "error" ? card.toastError : card.toastCanceled,
				variant: "error",
				link,
				focusTarget,
			});
	}

	return { starting: () => starting.size > 0 };
}
