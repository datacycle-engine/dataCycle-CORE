// importPreviewHtml (helpers/import_preview_helper.js) shows the text an import would write under the
// overwrite confirmation (#47881). The confirmation is set as innerHTML and the text can come from a
// service -- a pixie's suggestion -- so whatever it holds has to reach the modal as text.
import assert from "node:assert/strict";
import { test } from "node:test";
import { importPreviewHtml } from "../../app/assets/javascripts/helpers/import_preview_helper.js";

const preview = (text, label = "Neuer Text") =>
	`<div class="import-preview"><div class="import-preview-label">${label}</div><div class="import-preview-text">${text}</div></div>`;

test("wraps the incoming text in the preview box, under its label", () => {
	assert.equal(
		importPreviewHtml("Kirche vor Bergpanorama", "Neuer Text"),
		preview("Kirche vor Bergpanorama"),
	);
});

test("escapes markup instead of rendering it", () => {
	const html = importPreviewHtml('<img src=x onerror="alert(1)"> & Co', "Neuer Text");

	assert.equal(
		html,
		preview("&lt;img src=x onerror=&quot;alert(1)&quot;&gt; &amp; Co"),
	);
});

test("escapes the label as well", () => {
	assert.equal(
		importPreviewHtml("Text", "<b>Neu</b>"),
		preview("Text", "&lt;b&gt;Neu&lt;/b&gt;"),
	);
});

test("shows nothing for a value without text", () => {
	for (const value of [undefined, null, "", "  \n "])
		assert.equal(importPreviewHtml(value, "Neuer Text"), "");
});
