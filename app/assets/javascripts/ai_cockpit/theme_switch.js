/**
 * The footer's switch between the system's mode, light and dark. A choice of light or dark stays in
 * this browser under the key the switch names, and the layout applies it as data-ac-theme before the
 * next page paints; the system's mode is the page without data-ac-theme.
 *
 * @param {HTMLElement} group the [data-ai-cockpit-theme-switch] element
 * @param {HTMLElement} [root]
 */
export default function initThemeSwitch(
	group,
	root = document.documentElement,
) {
	const key = group.dataset.aiCockpitThemeSwitch;
	const press = (choice) => {
		for (const option of group.querySelectorAll("[data-theme-choice]"))
			option.setAttribute(
				"aria-pressed",
				String(option.dataset.themeChoice === choice),
			);
	};

	group.addEventListener("click", (event) => {
		const choice = event.target.closest("[data-theme-choice]")?.dataset
			.themeChoice;
		if (!choice) return;

		if (choice === "system") delete root.dataset.acTheme;
		else root.dataset.acTheme = choice;
		store(key, choice);
		press(choice);
	});

	press(root.dataset.acTheme ?? "system");
}

// a browser that refuses storage keeps the choice for this page only
function store(key, choice) {
	try {
		if (choice === "system") localStorage.removeItem(key);
		else localStorage.setItem(key, choice);
	} catch {}
}
