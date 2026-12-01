// the sticky header's height on a phone (stylesheets/ai_cockpit/_header.scss)
const HEADER_HEIGHT = 72;

/**
 * On a phone the dock leads back to the composer once it has scrolled out of view above, behind the
 * sticky header as well, and puts the focus into its field. While the composer shows, or lies further
 * down, the dock stays hidden and inert; from 640 px CSS hides it altogether (ac-mobile-only).
 *
 * @param {HTMLElement | null} dock ai_cockpit/_composer_dock.html.erb
 * @param {HTMLFormElement | null} form the composer
 */
export default function initComposerDock(dock, form) {
	if (!dock || !form) return;

	const input = form.querySelector("textarea");

	new IntersectionObserver(
		([entry]) => {
			const scrolledAway =
				!entry.isIntersecting && entry.boundingClientRect.top < HEADER_HEIGHT;
			dock.toggleAttribute("inert", !scrolledAway);
			dock.classList.toggle("ac-dock--shown", scrolledAway);
		},
		{ rootMargin: `-${HEADER_HEIGHT}px 0px 0px 0px` },
	).observe(form);

	dock.querySelector("button").addEventListener("click", () => {
		const motion = window.matchMedia("(prefers-reduced-motion: reduce)").matches
			? "auto"
			: "smooth";
		form.scrollIntoView({ behavior: motion, block: "center" });
		input.focus({ preventScroll: true });
	});
}
