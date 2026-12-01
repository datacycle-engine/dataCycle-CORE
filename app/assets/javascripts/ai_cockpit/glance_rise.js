/**
 * "Auf einen Blick" rises into place with the page (_rise.scss), and the workflows tile's answer
 * replaces it (ai_cockpit/workflows.html.erb). Mid-rise that would swap the rising card for one at
 * rest, so Turbo renders the replacement once the rise is over (turbo:before-stream-render). The
 * gauge's sweep waits for the rise as well (gauge_sweep.js).
 */

/**
 * @param {CustomEvent} event turbo:before-stream-render, whose target is the <turbo-stream>
 * @param {Promise<void>} risen when the glance stands
 */
export function deferGlance(event, risen) {
	if (event.target.getAttribute("target") !== "ac-glance") return;

	const render = event.detail.render;
	event.detail.render = async (stream) => {
		await risen;
		await render(stream);
	};
}

/**
 * @param {HTMLElement | null} glance "Auf einen Blick" as the page brought it
 */
export default function initGlanceRise(glance) {
	const rise = glance
		?.getAnimations?.()
		.find((animation) => animation.animationName === "ac-rise");
	if (!rise) return;

	const risen = rise.finished.then(
		() => {},
		() => {},
	);
	const defer = (event) => deferGlance(event, risen);
	document.addEventListener("turbo:before-stream-render", defer);
	risen.then(() =>
		document.removeEventListener("turbo:before-stream-render", defer),
	);
}
