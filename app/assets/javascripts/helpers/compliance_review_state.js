// Selection and final text of the compliancePixie review, kept free of the DOM so both modes (field
// wand, content check) share it and node --test can run it against the server's placement fixtures.
//
// The server issues every marker in exactly one serialized form, with the original text escaped
// inside and lookalikes in the source neutralized, so replacing a marker is a token swap, not a
// quote search: a selected marker becomes its suggestion as escaped text, any other marker gives
// back the text it wraps, unchanged.

const MARKER =
	/<span class="dc-compliance-finding" data-finding="(f\d+)">([^<]*)<\/span>/g;

// Escapes text the way the server serializes text nodes, so an unselected round trip is exact.
export function escapeText(text) {
	return String(text)
		.replaceAll("&", "&amp;")
		.replaceAll("<", "&lt;")
		.replaceAll(">", "&gt;")
		.replaceAll("\u00a0", "&nbsp;");
}

// The inverse for a plain-string field, whose final value is literal text.
export function unescapeText(html) {
	return String(html)
		.replaceAll("&nbsp;", "\u00a0")
		.replaceAll("&lt;", "<")
		.replaceAll("&gt;", ">")
		.replaceAll("&amp;", "&");
}

export function finalHtml(markedHtml, findings, selectedIds) {
	const selected = new Set(selectedIds);
	const byId = new Map(findings.map((finding) => [finding.id, finding]));

	return String(markedHtml).replace(MARKER, (_match, id, original) => {
		const finding = byId.get(id);
		if (!selected.has(id) || typeof finding?.suggestion !== "string")
			return original;

		return escapeText(finding.suggestion);
	});
}

export default class ComplianceReviewState {
	constructor({ markedHtml, findings = [], editorKind = "rich_text" }) {
		this.markedHtml = markedHtml || "";
		this.findings = findings;
		this.editorKind = editorKind;
		this.selected = new Set();
		this.manualValue = null;
	}

	get selectableIds() {
		return this.findings
			.filter((finding) => finding.selectable)
			.map((finding) => finding.id);
	}

	// Selection freezes once the final text was edited by hand; reset() unfreezes it.
	get frozen() {
		return this.manualValue !== null;
	}

	isSelected(id) {
		return this.selected.has(id);
	}

	toggle(id) {
		if (this.frozen || !this.selectableIds.includes(id)) return false;

		if (this.selected.has(id)) this.selected.delete(id);
		else this.selected.add(id);

		return true;
	}

	selectAll() {
		if (this.frozen) return false;

		this.selected = new Set(this.selectableIds);
		return true;
	}

	// The final value built from the current selection, as HTML (escaped text for plain strings).
	get generatedHtml() {
		return finalHtml(this.markedHtml, this.findings, this.selected);
	}

	get originalHtml() {
		return finalHtml(this.markedHtml, this.findings, []);
	}

	// What applying would write: the manual edit if there is one, otherwise the generated text.
	// A plain string is returned as literal text, a rich value as HTML.
	get finalValue() {
		if (this.manualValue !== null) return this.manualValue;

		const html = this.generatedHtml;
		return this.editorKind === "rich_text" ? html : unescapeText(html);
	}

	// A value equal to the generated one is not a manual edit, so an editor echoing back what it
	// was given (normalized the same way) does not freeze the selection.
	editManually(value, generated = this.finalValue) {
		this.manualValue = value === generated && !this.frozen ? null : value;
	}

	reset() {
		this.manualValue = null;
	}

	get changed() {
		return this.finalValue !== this.originalValue;
	}

	get originalValue() {
		const html = this.originalHtml;
		return this.editorKind === "rich_text" ? html : unescapeText(html);
	}
}
