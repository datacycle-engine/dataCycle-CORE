import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { describe, test } from "node:test";
import htmldiff from "../../app/assets/javascripts/components/htmldiff.js";
import ComplianceReviewState, {
	escapeText,
	finalHtml,
} from "../../app/assets/javascripts/helpers/compliance_review_state.js";

// The placement fixture Ruby's FindingPlacement is tested against: marked_html is what the server
// issues, selections[].html what the review has to turn it into.
const { cases } = JSON.parse(
	readFileSync(
		new URL("../fixtures/compliance_pixie/placement_cases.json", import.meta.url),
	),
);

const findingsOf = (example) =>
	example.findings.map((finding, index) => ({
		...finding,
		id: `f${index + 1}`,
		selectable: example.placements[index][1] === "marked",
	}));

describe("selection reproduces the server's placement fixtures", () => {
	for (const example of cases) {
		test(example.name, () => {
			for (const selection of example.selections) {
				assert.equal(
					finalHtml(example.marked_html, findingsOf(example), selection.selected),
					selection.html,
				);
			}
		});
	}
});

describe("review state", () => {
	const example = cases.find((c) => c.name.startsWith("repeated identical"));
	const state = () =>
		new ComplianceReviewState({
			markedHtml: example.marked_html,
			findings: findingsOf(example),
		});

	test("nothing is preselected and the final text starts as the original", () => {
		const review = state();
		assert.equal(review.selected.size, 0);
		assert.equal(review.finalValue, "<p>Grün und grün und Grün.</p>");
		assert.equal(review.changed, false);
	});

	test("select all, deselect one", () => {
		const review = state();
		review.selectAll();
		review.toggle("f1");
		assert.equal(review.finalValue, "<p>Grün und grün und zertifiziert grün.</p>");
		assert.equal(review.changed, true);
	});

	test("a manual edit freezes the selection until reset regenerates the text", () => {
		const review = state();
		review.toggle("f2");
		review.editManually("<p>Ganz anders.</p>");
		assert.equal(review.frozen, true);
		assert.equal(review.toggle("f1"), false);
		assert.equal(review.selectAll(), false);
		assert.equal(review.finalValue, "<p>Ganz anders.</p>");

		review.reset();
		assert.equal(review.frozen, false);
		assert.equal(review.finalValue, "<p>Grün und grün und zertifiziert grün.</p>");
	});

	test("an editor echoing the generated value is not a manual edit", () => {
		const review = state();
		review.editManually(review.finalValue);
		assert.equal(review.frozen, false);
	});

	test("findings without a selectable placement cannot be selected", () => {
		const review = new ComplianceReviewState({
			markedHtml: "<p>Unser Hotel.</p>",
			findings: [{ id: "f1", quote: "nachhaltig", selectable: false }],
		});
		assert.equal(review.toggle("f1"), false);
		review.selectAll();
		assert.equal(review.selected.size, 0);
	});

	test("a selected finding without a suggestion string keeps its text", () => {
		assert.equal(
			finalHtml(
				'<p><span class="dc-compliance-finding" data-finding="f1">grün</span></p>',
				[{ id: "f1", suggestion: null, selectable: true }],
				["f1"],
			),
			"<p>grün</p>",
		);
	});

	test("a plain string comes back as literal text", () => {
		const plain = cases.find((c) => c.editor_kind === "plain_text");
		const review = new ComplianceReviewState({
			markedHtml: plain.marked_html,
			findings: findingsOf(plain),
			editorKind: "plain_text",
		});
		assert.equal(review.finalValue, plain.source);
		review.toggle("f1");
		assert.equal(review.finalValue, "a <script>alert(1)</script> & b");
	});

	test("model strings never become markup", () => {
		assert.equal(
			escapeText('<img src=x onerror="a()">& '),
			'&lt;img src=x onerror="a()"&gt;&amp;&nbsp;',
		);
	});
});

describe("diff tokenizer", () => {
	test("keeps umlauts, ß and combining marks inside their word", () => {
		const tokens = htmldiff.html_to_tokens("gemütlich Straße Café");
		assert.deepEqual(tokens, ["gemütlich", " ", "Straße", " ", "Café"]);
	});

	test("marks a changed German word as one change", () => {
		assert.equal(
			htmldiff("<p>ein gemütliches Hotel</p>", "<p>ein grünes Hotel</p>"),
			"<p>ein <del>gemütliches</del><ins>grünes</ins> Hotel</p>",
		);
	});

	// unchanged by the Unicode fix: a punctuation mark starts a token the next letters join
	test("English punctuation tokenizes as before", () => {
		const tokens = htmldiff.html_to_tokens("green, eco-friendly!");
		assert.deepEqual(tokens, ["green", ",", " ", "eco", "-friendly", "!"]);
	});

	test("keeps emoji and CJK Ext-B characters whole", () => {
		assert.equal(
			htmldiff("<p>Hotel 😀 ok</p>", "<p>Hotel 😁 ok</p>"),
			"<p>Hotel <del>😀</del><ins>😁</ins> ok</p>",
		);
		assert.deepEqual(htmldiff.html_to_tokens("𠀋𠀌 x"), ["𠀋𠀌", " ", "x"]);
	});

	test("an entity stays one token, so a change after it keeps its semicolon", () => {
		assert.equal(
			htmldiff("<p>a&nbsp;b</p>", "<p>a&nbsp;x</p>"),
			"<p>a&nbsp;<del>b</del><ins>x</ins></p>",
		);
		assert.deepEqual(htmldiff.html_to_tokens("&#39;x&amp;y"), [
			"&#39;",
			"x",
			"&amp;",
			"y",
		]);
	});
});
