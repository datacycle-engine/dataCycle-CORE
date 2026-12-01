// The dataPixies' comparison (#47876): the improvement dialog and the compliance review render the
// same two columns.
import assert from "node:assert/strict";
import { test } from "node:test";
import { diffColumns } from "../../app/assets/javascripts/helpers/diff_columns.js";

const titles = { before: "Aktueller Text", after: "Endfassung" };

test("the current text marks what goes, the new text what comes, each under its title", () => {
	const html = diffColumns("<p>Ein schöner Weg.</p>", "<p>Ein steiler Weg.</p>", titles);

	assert.match(html, /Aktueller Text<\/div><div class="ai-lector-diff-text"><p>Ein <del>schöner<\/del> Weg\.<\/p>/);
	assert.match(html, /Endfassung<\/div><div class="ai-lector-diff-text"><p>Ein <ins>steiler<\/ins> Weg\.<\/p>/);
});

test("a title is text, not markup", () => {
	const html = diffColumns("a", "b", { before: "<b>alt</b>", after: "neu" });

	assert.ok(html.includes("&lt;b&gt;alt&lt;/b&gt;"));
});
