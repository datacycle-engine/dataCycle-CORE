/**
 * The toasts of the start page (ai_cockpit/_toasts.html.erb), after the prototype's useToasts: a
 * toast stays while the pointer or the focus is in it, Escape closes it, and an error stays until it
 * is closed. A toast removed while the focus is in it hands the focus to the control it belongs to,
 * which a frame may have rendered anew meanwhile, hence a function that finds it.
 */
export default class Toasts {
	/**
	 * @param {HTMLElement} region holds a polite region ([data-ai-cockpit-toasts="status"]) and an
	 *   assertive one ([data-ai-cockpit-toasts="alert"])
	 * @param {HTMLTemplateElement} template
	 */
	constructor(region, template) {
		this.region = region;
		this.template = template;
	}

	/**
	 * @param {object} toast
	 * @param {string} toast.title
	 * @param {"light"|"error"} [toast.variant]
	 * @param {"pause"|"play"|"check"|"error"} [toast.icon] the error variant's by default, a pause
	 *   for the light one
	 * @param {{label: string, run: () => void}} [toast.action]
	 * @param {{label: string, href: string}} [toast.link]
	 * @param {number|null} [toast.duration] milliseconds, null to stay
	 * @param {() => HTMLElement|null} [toast.focusTarget]
	 * @returns {HTMLElement}
	 */
	show({
		title,
		variant = "light",
		icon = variant === "error" ? "error" : "pause",
		action,
		link,
		duration = null,
		focusTarget,
	}) {
		const element = this.template.content.firstElementChild.cloneNode(true);
		element.classList.add(`ac-toast--${variant}`);
		element.querySelector("[data-toast-title]").textContent = title;
		for (const other of element.querySelectorAll(
			`[data-toast-icon]:not([data-toast-icon="${icon}"])`,
		))
			other.remove();

		if (link) {
			const anchor = element.querySelector("[data-toast-link]");
			anchor.textContent = link.label;
			anchor.href = link.href;
			anchor.hidden = false;
		}

		const actionButton = element.querySelector("[data-toast-action]");
		if (action) {
			actionButton.textContent = action.label;
			actionButton.hidden = false;
			actionButton.addEventListener("click", () => {
				this.#dismiss(element, focusTarget);
				action.run();
			});
		}

		element
			.querySelector("[data-toast-close]")
			.addEventListener("click", () => this.#dismiss(element, focusTarget));
		element.addEventListener("keydown", (event) => {
			if (event.key === "Escape") this.#dismiss(element, focusTarget);
		});
		if (duration !== null)
			this.#expireAfter(element, duration, () =>
				this.#dismiss(element, focusTarget),
			);

		this.region
			.querySelector(
				`[data-ai-cockpit-toasts="${variant === "error" ? "alert" : "status"}"]`,
			)
			.append(element);
		return element;
	}

	/**
	 * @param {HTMLElement} element
	 * @param {() => HTMLElement|null} [focusTarget]
	 */
	#dismiss(element, focusTarget) {
		if (!element.isConnected) return;

		const hadFocus = element.contains(document.activeElement);
		element.remove();
		if (!hadFocus) return;

		const target = focusTarget?.();
		(target?.isConnected ? target : document.getElementById("main"))?.focus();
	}

	/**
	 * A countdown that pauses while the pointer or the focus is in the toast.
	 */
	#expireAfter(element, duration, expire) {
		let remaining = duration;
		let startedAt;
		let timer = null;
		const start = () => {
			if (timer !== null) return;
			startedAt = Date.now();
			timer = setTimeout(expire, remaining);
		};
		const hold = () => {
			if (timer === null) return;
			clearTimeout(timer);
			timer = null;
			remaining -= Date.now() - startedAt;
		};

		element.addEventListener("pointerenter", hold);
		element.addEventListener("focusin", hold);
		element.addEventListener("pointerleave", () => {
			if (!element.contains(document.activeElement)) start();
		});
		element.addEventListener("focusout", (event) => {
			if (!element.contains(event.relatedTarget) && !element.matches(":hover"))
				start();
		});
		start();
	}
}
