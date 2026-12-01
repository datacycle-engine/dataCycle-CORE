/**
 * A menu button after the ARIA pattern (https://www.w3.org/WAI/ARIA/apg/patterns/menu-button/):
 * opening focuses the chosen item of a menu of radio items, or else the first item; the arrow keys
 * cycle through the items, Home and End jump to the first and the last, Escape and every choice
 * close the menu and return the focus to the button. Tab and a click outside close it without
 * moving the focus, which is elsewhere by then.
 *
 * The button's aria-controls names what it opens: the menu itself, as the account menu, or a
 * popover (.ac-popover) holding the menu below a heading, as the composer's menus. A popover lies
 * fixed below its button, within the viewport, or above the button where the viewport would cut it
 * off below; scrolling or resizing the page closes it, as it would leave its button behind.
 */
export default class MenuButton {
	constructor(root) {
		this.root = root;
		this.button = root.querySelector('[aria-haspopup="menu"]');
		this.popup = document.getElementById(
			this.button.getAttribute("aria-controls"),
		);
		this.menu = this.popup.matches('[role="menu"]')
			? this.popup
			: this.popup.querySelector('[role="menu"]');

		this.button.addEventListener("click", (event) =>
			this.popup.hidden ? this.open(event) : this.close(),
		);
		this.popup.addEventListener("keydown", (event) => this.#onKeydown(event));
		this.menu.addEventListener("click", (event) => {
			if (event.target.closest('[role^="menuitem"]')) this.close();
		});

		// the document's and the window's listeners end with the menu, which a tile's reload may drop
		const listeners = new AbortController();
		const outside = (handler) => (event) => {
			if (!root.isConnected) listeners.abort();
			else if (!this.popup.hidden) handler(event);
		};
		document.addEventListener(
			"click",
			outside((event) => {
				if (!root.contains(event.target)) this.close(false);
			}),
			{ signal: listeners.signal },
		);
		if (this.#floats) {
			for (const type of ["scroll", "resize"])
				window.addEventListener(
					type,
					outside(() => this.close(false)),
					{ signal: listeners.signal },
				);
		}
	}

	get items() {
		return [...this.menu.querySelectorAll('[role^="menuitem"]')];
	}

	/**
	 * @param {MouseEvent} [event] the click that opens it, where a popover with data-at-pointer opens
	 */
	open(event) {
		this.popup.hidden = false;
		this.button.setAttribute("aria-expanded", "true");
		if (this.#floats) this.#place(event);
		(this.menu.querySelector('[aria-checked="true"]') ?? this.items[0])?.focus({
			preventScroll: true,
		});
	}

	close(returnFocus = true) {
		this.popup.hidden = true;
		this.button.setAttribute("aria-expanded", "false");
		if (returnFocus) this.button.focus();
	}

	get #floats() {
		return this.popup.classList.contains("ac-popover");
	}

	// below the button, or above it where the viewport would cut it off; a popover with
	// data-at-pointer, as the tile "Neuer Workflow" has, where the click was, or amid the button for
	// the keyboard
	#place(event) {
		const margin = 8;
		const button = this.button.getBoundingClientRect();
		const { width, height } = this.popup.getBoundingClientRect();
		let left = button.left;
		let top = button.bottom + margin;

		if ("atPointer" in this.popup.dataset) {
			const pointer = event?.detail > 0;
			left = pointer
				? event.clientX - 18
				: button.left + (button.width - width) / 2;
			top = pointer
				? event.clientY + 10
				: button.top + (button.height - height) / 2;
			if (pointer && top + height > window.innerHeight - margin)
				top = event.clientY - 10 - height;
		} else if (top + height > window.innerHeight - margin) {
			const above = button.top - margin - height;
			if (above >= margin) top = above;
		}

		this.popup.style.left = `${Math.max(margin, Math.min(left, window.innerWidth - width - margin))}px`;
		this.popup.style.top = `${Math.max(margin, top)}px`;
	}

	#move(delta) {
		const items = this.items;
		const current = items.indexOf(document.activeElement);
		items[(current + delta + items.length) % items.length]?.focus();
	}

	#onKeydown(event) {
		switch (event.key) {
			case "ArrowDown":
				event.preventDefault();
				this.#move(1);
				break;
			case "ArrowUp":
				event.preventDefault();
				this.#move(-1);
				break;
			case "Home":
				event.preventDefault();
				this.items[0]?.focus();
				break;
			case "End":
				event.preventDefault();
				this.items.at(-1)?.focus();
				break;
			case "Escape":
				event.preventDefault();
				this.close();
				break;
			case "Tab":
				this.close(false);
				break;
		}
	}
}
