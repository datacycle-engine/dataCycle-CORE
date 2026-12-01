// The improvement's comparison side by side (#47876): the current text marks what goes, the
// suggestion what comes, and each side keeps its own paragraphs.
import assert from "node:assert/strict";
import { test } from "node:test";
import htmldiff from "../../app/assets/javascripts/components/htmldiff.js";

test("each side marks only its own part of a replaced word", () => {
	assert.deepEqual(
		htmldiff.split("<p>Ein schöner Weg.</p>", "<p>Ein steiler Weg.</p>"),
		["<p>Ein <del>schöner</del> Weg.</p>", "<p>Ein <ins>steiler</ins> Weg.</p>"],
	);
});

test("a paragraph the suggestion adds splits no paragraph of the current text", () => {
	const [before, after] = htmldiff.split(
		"<p>Erster Absatz.</p>",
		"<p>Erster Absatz.</p><p>Zweiter Absatz.</p>",
	);

	assert.equal(before, "<p>Erster Absatz.</p>");
	assert.equal(after, "<p>Erster Absatz.</p><p><ins>Zweiter Absatz.</ins></p>");
});

test("an unchanged text is the same on both sides", () => {
	assert.deepEqual(htmldiff.split("Gleich.", "Gleich."), ["Gleich.", "Gleich."]);
});
