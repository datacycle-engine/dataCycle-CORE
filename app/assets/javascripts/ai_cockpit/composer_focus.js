/**
 * Focus on the chat: while the focus is in the composer, its field or one of its buttons as in the
 * demo, the rest of the page recedes behind a veil (html.ac-focus, stylesheets/ai_cockpit/
 * _composer_focus.scss). Its own menus keep it; Escape, a click beside the composer or the focus
 * leaving it bring the page back. An Escape that a menu already took to close itself does not.
 *
 * @param {HTMLFormElement | null} form the composer (ai_cockpit/_composer.html.erb)
 */
export default function initComposerFocus(form) {
	if (!form) return;

	const root = document.documentElement;
	const input = form.querySelector("textarea");
	const focus = (on) => root.classList.toggle("ac-focus", on);

	form.addEventListener("focusin", () => focus(true));
	form.addEventListener("focusout", (event) => {
		if (!keepsFocus(form, event.relatedTarget)) focus(false);
	});
	form.addEventListener("keydown", (event) => {
		if (event.key !== "Escape" || event.defaultPrevented) return;
		if (!root.classList.contains("ac-focus")) return;

		focus(false);
		input.blur();
	});
	document.addEventListener("pointerdown", (event) => {
		if (!keepsFocus(form, event.target)) focus(false);
	});
}

/**
 * The questions a first visit finds below the composer (ai_cockpit/_example_prompts.html.erb) rise
 * above the veil with it, so that a question picked while the field has the focus replaces the one
 * picked before with a single click, as fillPrompt in composer.js means to.
 *
 * @param {HTMLFormElement} form the composer
 * @param {Element | null} element where the pointer went down or the focus moved to, null where the
 *   focus left the page
 * @returns {boolean} whether the focus on the chat stays
 */
export function keepsFocus(form, element) {
	if (!element) return false;

	return (
		form.contains(element) || Boolean(element.closest(".ac-example-prompts"))
	);
}
