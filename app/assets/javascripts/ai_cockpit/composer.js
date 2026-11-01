import { chatUrl } from "./chat_url.js";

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
		this.modelSelects = [...form.querySelectorAll("[data-ai-cockpit-model]")];
		this.toolChips = [...form.querySelectorAll("[data-ai-cockpit-tool]")];
		this.maxUrlLength = Number(form.dataset.maxUrlLength);

		this.input.addEventListener("input", () => this.#update());
		this.input.addEventListener("keydown", (event) => this.#sendOnEnter(event));
		form.addEventListener("submit", (event) => this.#start(event));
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
			modelId: this.modelSelects[0]?.value ?? "",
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

	// the desktop and the mobile select show the same models under labels of their own length
	#selectModel(id) {
		for (const select of this.modelSelects) select.value = id;
	}

	#toggleTool(chip) {
		chip.setAttribute(
			"aria-pressed",
			String(chip.getAttribute("aria-pressed") !== "true"),
		);
		this.#update();
	}
}
