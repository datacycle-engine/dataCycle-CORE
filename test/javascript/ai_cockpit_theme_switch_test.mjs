// The footer's switch between the system's mode, light and dark (javascripts/ai_cockpit/theme_switch.js),
// against fakes of the switch, the root element and localStorage.
import assert from "node:assert/strict";
import { afterEach, test } from "node:test";
import initThemeSwitch from "../../app/assets/javascripts/ai_cockpit/theme_switch.js";

const KEY = "dc-ai-cockpit-theme";

function fakeSwitch() {
	const options = ["system", "light", "dark"].map((choice) => ({
		dataset: { themeChoice: choice },
		attributes: {},
		setAttribute(name, value) {
			this.attributes[name] = value;
		},
		closest() {
			return this;
		},
	}));
	let onClick;

	return {
		dataset: { aiCockpitThemeSwitch: KEY },
		querySelectorAll: () => options,
		addEventListener(type, handler) {
			if (type === "click") onClick = handler;
		},
		click(choice) {
			onClick({
				target: options.find((option) => option.dataset.themeChoice === choice),
			});
		},
		pressed: () =>
			options
				.filter((option) => option.attributes["aria-pressed"] === "true")
				.map((option) => option.dataset.themeChoice),
	};
}

function fakeStorage({ refuses = false } = {}) {
	const items = new Map();
	const guard = () => {
		if (refuses) throw new Error("SecurityError");
	};

	return {
		items,
		getItem: (key) => (guard(), items.get(key) ?? null),
		setItem: (key, value) => (guard(), items.set(key, value)),
		removeItem: (key) => (guard(), items.delete(key)),
	};
}

afterEach(() => {
	delete globalThis.localStorage;
});

test("the switch presses what the layout applied, the system's mode without data-ac-theme", () => {
	globalThis.localStorage = fakeStorage();
	const system = fakeSwitch();
	const dark = fakeSwitch();

	initThemeSwitch(system, { dataset: {} });
	initThemeSwitch(dark, { dataset: { acTheme: "dark" } });

	assert.deepEqual(system.pressed(), ["system"]);
	assert.deepEqual(dark.pressed(), ["dark"]);
});

test("a choice of light or dark applies at once and stays in the browser", () => {
	globalThis.localStorage = fakeStorage();
	const group = fakeSwitch();
	const root = { dataset: {} };
	initThemeSwitch(group, root);

	group.click("dark");

	assert.equal(root.dataset.acTheme, "dark");
	assert.equal(localStorage.items.get(KEY), "dark");
	assert.deepEqual(group.pressed(), ["dark"]);
});

test("the system's mode drops the stored choice", () => {
	globalThis.localStorage = fakeStorage();
	localStorage.items.set(KEY, "light");
	const group = fakeSwitch();
	const root = { dataset: { acTheme: "light" } };
	initThemeSwitch(group, root);

	group.click("system");

	assert.equal("acTheme" in root.dataset, false);
	assert.equal(localStorage.items.has(KEY), false);
	assert.deepEqual(group.pressed(), ["system"]);
});

test("a browser that refuses storage still switches the page", () => {
	globalThis.localStorage = fakeStorage({ refuses: true });
	const group = fakeSwitch();
	const root = { dataset: {} };
	initThemeSwitch(group, root);

	group.click("light");

	assert.equal(root.dataset.acTheme, "light");
	assert.deepEqual(group.pressed(), ["light"]);
});
