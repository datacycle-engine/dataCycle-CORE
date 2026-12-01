// The address the AI cockpit's composer hands a question over to Open WebUI with, and how a chosen
// prompt joins the question (javascripts/ai_cockpit/chat_url.js and composer.js).
import assert from "node:assert/strict";
import { test } from "node:test";
import { chatUrl } from "../../app/assets/javascripts/ai_cockpit/chat_url.js";
import {
	fillPrompt,
	focusesField,
	syncModel,
} from "../../app/assets/javascripts/ai_cockpit/composer.js";

const chat = {
	base: "https://ai.example.com",
	prompt: "Welche Events laufen am Wochenende?",
	modelId: "datacycle-fast",
	toolIds: ["server:mcp:datacycle", "server:mcp:my_workflows"],
};

test("chatUrl hands over question, model and the tool servers as one comma-separated list", () => {
	const url = new URL(chatUrl(chat));

	assert.equal(url.origin + url.pathname, "https://ai.example.com/");
	assert.equal(url.searchParams.get("q"), chat.prompt);
	assert.equal(url.searchParams.get("model"), "datacycle-fast");
	assert.equal(url.searchParams.get("tools"), "server:mcp:datacycle,server:mcp:my_workflows");
});

test("chatUrl leaves out tools when no data source is on, and keeps the line breaks of the question", () => {
	const url = new URL(chatUrl({ ...chat, prompt: "Zeile 1\nZeile 2", toolIds: [] }));

	assert.equal(url.searchParams.has("tools"), false);
	assert.equal(url.searchParams.get("q"), "Zeile 1\nZeile 2");
});

test("chatUrl leaves the model to Open WebUI's default when none is chosen", () => {
	const url = new URL(chatUrl({ ...chat, modelId: "" }));

	assert.equal(url.searchParams.has("model"), false);
});

test("chatUrl takes the base with or without its trailing slashes", () => {
	assert.equal(
		chatUrl({ ...chat, base: "https://ai.example.com//" }),
		chatUrl(chat),
	);
});

test("fillPrompt puts a prompt into an empty field as it is", () => {
	assert.equal(fillPrompt("  ", "Event-Daten prüfen", null).value, "Event-Daten prüfen");
});

test("fillPrompt adds a prompt below the user's own text", () => {
	const { value } = fillPrompt("Für die Presse: \n", "Pressetext übersetzen", null);

	assert.equal(value, "Für die Presse:\n\nPressetext übersetzen");
});

test("fillPrompt replaces the previous prompt as long as the field still holds it", () => {
	const first = fillPrompt("Für die Presse:", "Pressetext übersetzen", null);
	const second = fillPrompt(first.value, "Event-Daten prüfen", first.pick);

	assert.equal(second.value, "Für die Presse:\n\nEvent-Daten prüfen");
});

test("fillPrompt keeps the previous prompt once the user has edited the field", () => {
	const first = fillPrompt("", "Pressetext übersetzen", null);
	const second = fillPrompt(`${first.value} ins Englische`, "Event-Daten prüfen", first.pick);

	assert.equal(second.value, "Pressetext übersetzen ins Englische\n\nEvent-Daten prüfen");
});

test("focusesField takes a click on the composer's box to the field, but not one on its controls", () => {
	const at = (control) => ({ closest: (selector) => (control && selector.split(", ").includes(control) ? {} : null) });

	assert.equal(focusesField(at(null)), true);
	for (const control of ["button", "a", "textarea", "label", '[role="menuitemradio"]', ".ac-popover"])
		assert.equal(focusesField(at(control)), false, control);
});

test("syncModel puts the model chosen in one select into the hidden field and the other select", () => {
	const field = { value: "datacycle-medium" };
	const selects = [{ value: "datacycle-medium" }, { value: "datacycle-medium" }];

	syncModel("datacycle-free", field, selects);

	assert.deepEqual([field.value, ...selects.map((select) => select.value)], ["datacycle-free", "datacycle-free", "datacycle-free"]);
});
