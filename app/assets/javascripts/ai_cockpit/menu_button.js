/**
 * A menu button after the ARIA pattern (https://www.w3.org/WAI/ARIA/apg/patterns/menu-button/):
 * opening focuses the first item, the arrow keys cycle through the items, Escape and every choice
 * close the menu and return the focus to the button. Tab and a click outside close it without
 * moving the focus, which is elsewhere by then.
 */
export default class MenuButton {
	constructor(root) {
		this.root = root;
		this.button = root.querySelector('[aria-haspopup="menu"]');
		this.menu = root.querySelector('[role="menu"]');

		this.button.addEventListener("click", () =>
			this.menu.hidden ? this.open() : this.close(),
		);
		this.menu.addEventListener("keydown", (event) => this.#onKeydown(event));
		this.menu.addEventListener("click", (event) => {
			if (event.target.closest('[role="menuitem"]')) this.close();
		});
		document.addEventListener("click", (event) => {
			if (!this.menu.hidden && !root.contains(event.target)) this.close(false);
		});
	}

	get items() {
		return [...this.menu.querySelectorAll('[role="menuitem"]')];
	}

	open() {
		this.menu.hidden = false;
		this.button.setAttribute("aria-expanded", "true");
		this.items[0]?.focus();
	}

	close(returnFocus = true) {
		this.menu.hidden = true;
		this.button.setAttribute("aria-expanded", "false");
		if (returnFocus) this.button.focus();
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
