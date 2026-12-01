import { chatUrl } from "./chat_url.js";

/**
 * More models than the menu holds come in two selects, the full labels and the names alone
 * (ai_cockpit/_model_select.html.erb): the model chosen in either goes into the hidden field the
 * address takes, and into the other select.
 *
 * @param {string} id the model chosen
 * @param {{ value: string }} field the hidden model field
 * @param {Array<{ value: string }>} selects
 */
export function syncModel(id, field, selects) {
	field.value = id;
	for (const select of selects) select.value = id;
}

// the composer's controls and menus, a click on which means them rather than the field
const CONTROLS =
	'button, a, input, select, textarea, label, [role="menu"], [role="menuitem"], [role="menuitemradio"], .ac-popover';

/**
 * A click anywhere in the composer's box puts the caret into its field, as the demo's does since
 * 16.11.2026, unless it meant one of the composer's controls.
 *
 * @param {Element} target where the click landed in the composer
 * @returns {boolean} whether the click takes the caret to the field
 */
export function focusesField(target) {
	return !target.closest(CONTROLS);
}

/**
 * A prompt chosen on the page joins the question below the user's own text; choosing another one
 * replaces it as long as the field still holds it unchanged.
 *
 * @param {string} current the field's text
 * @param {string} prompt
 * @param {{ before: string, after: string } | null} lastPick what the previous call returned as pick
 * @returns {{ value: string, pick: { before: string, after: string } }}
 */
export function fillPrompt(current, prompt, lastPick) {
	const before =
		lastPick && current === lastPick.after ? lastPick.before : current;
	const value = before.trim() ? `${before.trimEnd()}\n\n${prompt}` : prompt;

	return { value, pick: { before, after: value } };
}

/**
 * The composer of the start page (ai_cockpit/_composer.html.erb) hands the question over to Open
 * WebUI. Enter sends, Shift+Enter breaks the line, and the start button stays disabled while the
 * field is empty or the address grows past what Open WebUI takes. The prompt buttons anywhere on
 * the page, the tiles' included, fill the field.
 */
export default class Composer {
	#lastPick = null;

	constructor(form) {
		this.form = form;
		this.input = form.querySelector("textarea");
		this.startButton = form.querySelector('button[type="submit"]');
		this.tooLongAlert = form.querySelector('[role="alert"]');
		this.modelInput = form.querySelector("[data-ai-cockpit-model]");
		this.modelButton = form.querySelector("[data-ai-cockpit-model-button]");
		this.modelSelects = [
			...form.querySelectorAll("[data-ai-cockpit-model-select]"),
		];
		this.toolChips = [...form.querySelectorAll("[data-ai-cockpit-tool]")];
		this.maxUrlLength = Number(form.dataset.maxUrlLength);

		this.input.addEventListener("input", () => this.#update());
		this.input.addEventListener("keydown", (event) => this.#sendOnEnter(event));
		form.addEventListener("submit", (event) => this.#start(event));
		form.addEventListener("click", (event) => {
			const choice = event.target.closest("[data-ai-cockpit-model-choice]");
			if (choice) this.#chooseModel(choice);
			else if (focusesField(event.target)) this.#focusField();
		});
		for (const select of this.modelSelects)
			select.addEventListener("change", () => this.#selectModel(select.value));
		for (const chip of this.toolChips)
			chip.addEventListener("click", () => this.#toggleTool(chip));
		document.addEventListener("click", (event) => {
			const button = event.target.closest("[data-ai-cockpit-prompt]");
			if (button) this.fill(button.dataset.aiCockpitPrompt);
		});

		this.#update();
	}

	fill(prompt) {
		const { value, pick } = fillPrompt(
			this.input.value,
			prompt,
			this.#lastPick,
		);
		this.input.value = value;
		this.#lastPick = pick;
		this.#update();
		this.input.focus();
		this.input.setSelectionRange(value.length, value.length);
	}

	get url() {
		return chatUrl({
			base: this.form.action,
			prompt: this.input.value,
			modelId: this.modelInput?.value ?? "",
			toolIds: this.toolChips
				.filter((chip) => chip.getAttribute("aria-pressed") === "true")
				.map((chip) => chip.dataset.aiCockpitTool),
		});
	}

	#update() {
		const empty = this.input.value.trim() === "";
		const tooLong = !empty && this.url.length > this.maxUrlLength;

		this.tooLongAlert.hidden = !tooLong;
		if (tooLong)
			this.input.setAttribute("aria-describedby", this.tooLongAlert.id);
		else this.input.removeAttribute("aria-describedby");
		this.startButton.disabled = empty || tooLong;
	}

	#sendOnEnter(event) {
		if (event.key !== "Enter" || event.shiftKey || event.isComposing) return;

		event.preventDefault();
		this.form.requestSubmit();
	}

	#start(event) {
		event.preventDefault();
		if (!this.startButton.disabled) window.location.assign(this.url);
	}

	// the menu's radio items name the model the address carries, and the button repeats the choice
	#chooseModel(choice) {
		this.modelInput.value = choice.dataset.aiCockpitModelChoice;
		for (const item of this.form.querySelectorAll(
			"[data-ai-cockpit-model-choice]",
		))
			item.setAttribute("aria-checked", String(item === choice));

		this.modelButton.setAttribute("aria-label", choice.dataset.buttonLabel);
		this.modelButton.querySelector(
			"[data-ai-cockpit-model-label]",
		).textContent = choice.dataset.label;
		const route = choice.querySelector(".ac-route")?.dataset.route;
		const buttonRoute = this.modelButton.querySelector(".ac-route").dataset;
		if (route) buttonRoute.route = route;
		else delete buttonRoute.route;
		this.#update();
	}

	// the caret goes to the end of the question, unless the field has it already
	#focusField() {
		if (document.activeElement === this.input) return;

		this.input.focus();
		const end = this.input.value.length;
		this.input.setSelectionRange(end, end);
	}

	// more models than the menu holds come in two selects, the full labels and the names alone
	// (ai_cockpit/_model_select.html.erb): either one names the model and sets the other
	#selectModel(id) {
		syncModel(id, this.modelInput, this.modelSelects);
		this.#update();
	}

	#toggleTool(chip) {
		chip.setAttribute(
			"aria-pressed",
			String(chip.getAttribute("aria-pressed") !== "true"),
		);
		this.#update();
	}
}
