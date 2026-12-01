import escapeHtml from "lodash/escape.js";
import htmldiff from "../components/htmldiff.js";

// The comparison of two texts the dataPixies show (#47876): the current text on the left, marking
// what goes, and the new one on the right, marking what comes. The improvement dialog and the
// compliance review both render it, so their comparisons look alike.
//
// +before+ and +after+ are HTML their caller already sanitized or escaped; the titles are text.
export function diffColumns(before, after, titles) {
	const [left, right] = htmldiff.split(before, after);
	const column = (title, html) =>
		`<section class="ai-lector-diff-column"><div class="ai-lector-diff-column-title">${escapeHtml(title)}</div><div class="ai-lector-diff-text">${html}</div></section>`;

	return `<div class="ai-lector-diff-columns">${column(titles.before, left)}${column(titles.after, right)}</div>`;
}
