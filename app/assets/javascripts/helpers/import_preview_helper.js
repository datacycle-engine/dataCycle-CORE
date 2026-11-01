import escapeHtml from "lodash/escape.js";

const PREVIEW_BLOCKS = "p, li, h1, h2, h3, h4, h5, h6, blockquote, pre, div";

/**
 * The text a rich text import would write, for its preview. The HTML is parsed into an inert
 * document, where neither scripts nor event handlers run: Quill's clipboard.convert writes it into
 * the live page, so an onerror in it would run before the question was even answered. Line breaks
 * and block ends become newlines, so paragraphs and list items keep their lines.
 *
 * @param {string} [html]
 * @returns {string}
 */
export function importPreviewText(html) {
	const { body } = new DOMParser().parseFromString(
		(html ?? "").replace(/>\s*\n\s*</g, "><"),
		"text/html",
	);
	for (const br of body.querySelectorAll("br")) br.replaceWith("\n");
	for (const block of body.querySelectorAll(PREVIEW_BLOCKS)) block.append("\n");

	return body.textContent;
}

/**
 * The text an import would write, as the overwrite confirmation shows it under its question
 * (#47881): asked whether to replace a field's text, a reader otherwise cannot tell what replaces
 * it.
 *
 * The confirmation is set as innerHTML and the text can come from a service -- a pixie's
 * suggestion -- so it is escaped here rather than trusted. A caller holding markup (the rich text
 * editor) passes importPreviewText of it, not its HTML.
 *
 * Its own module rather than part of dom_element_helpers, whose extensionless imports node's test
 * runner cannot resolve.
 *
 * @param {string} [text] the incoming value, as text
 * @param {string} label the caption above the text ("Neuer Text"), escaped like the text
 * @returns {string} the preview's HTML, or "" when there is no text to show
 */
export function importPreviewHtml(text, label) {
	const value = text?.trim();
	if (!value) return "";

	return `<div class="import-preview"><div class="import-preview-label">${escapeHtml(label)}</div><div class="import-preview-text">${escapeHtml(value)}</div></div>`;
}
