/**
 * Each tile of the start page loads in a Turbo Frame of its own (AiCockpitController). An answer
 * without the frame that came through a redirect met an expired session or a permission taken
 * away, which the whole page has to handle: reloading it leads to the sign in or back to the
 * backend. Any other failure stays in its tile, with the error of ai_cockpit/_tile_error.html.erb
 * and a retry, after which the focus moves to the tile's heading.
 *
 * @param {HTMLTemplateElement} errorTemplate
 */
export default function initTileFrames(errorTemplate) {
	document.addEventListener("turbo:frame-missing", (event) => {
		event.preventDefault();
		if (event.detail.response.redirected) window.location.reload();
		else showError(event.target, errorTemplate);
	});

	document.addEventListener("turbo:fetch-request-error", (event) => {
		if (event.target.matches?.("turbo-frame"))
			showError(event.target, errorTemplate);
	});

	document.addEventListener("click", (event) => {
		const retry = event.target.closest("[data-ai-cockpit-tile-retry]");
		if (!retry) return;

		const frame = retry.closest("turbo-frame");
		frame.dataset.aiCockpitRefocus = "";
		frame.reload();
	});

	document.addEventListener("turbo:frame-load", (event) =>
		refocusAfterRetry(event.target),
	);
}

function showError(frame, errorTemplate) {
	frame.querySelector("[data-ai-cockpit-tile-loading]")?.remove();
	frame
		.querySelector("[data-ai-cockpit-tile-body]")
		?.replaceChildren(errorTemplate.content.cloneNode(true));
	refocusAfterRetry(frame);
}

function refocusAfterRetry(frame) {
	if (!("aiCockpitRefocus" in frame.dataset)) return;

	delete frame.dataset.aiCockpitRefocus;
	frame.querySelector("h2")?.focus();
}
