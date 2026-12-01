// Which clicks and focus moves keep the composer's focus mode (javascripts/ai_cockpit/composer_focus.js).
import assert from "node:assert/strict";
import { test } from "node:test";
import { keepsFocus } from "../../app/assets/javascripts/ai_cockpit/composer_focus.js";

const inside = { closest: () => null };
const question = { closest: (selector) => (selector === ".ac-example-prompts" ? {} : null) };
const elsewhere = { closest: () => null };
const form = { contains: (element) => element === inside };

test("keepsFocus keeps the focus mode inside the composer and on the questions to try below it", () => {
	assert.equal(keepsFocus(form, inside), true);
	assert.equal(keepsFocus(form, question), true);
});

test("keepsFocus ends the focus mode anywhere else, and where the focus leaves the page", () => {
	assert.equal(keepsFocus(form, elsewhere), false);
	assert.equal(keepsFocus(form, null), false);
});
