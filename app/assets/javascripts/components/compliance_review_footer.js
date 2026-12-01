import { element, iconButton } from "../helpers/compliance_review_dom.js";
import { writeToClipboard } from "./copy_to_clipboard";

// The review's footer: the disclaimer, and the one action the field offers. An editable field
// applies through the adapter's onApply, unless the content check collects every field's final
// value itself (collected); a read-only field offers its final text for copying into its source
// system.
export default class ComplianceReviewFooter {
	constructor({ texts, rich, editable, collected, onApply, signal }) {
		this.texts = texts;
		this.rich = rich;
		this.editable = editable;
		this.collected = collected;
		this.onApply = onApply;
		this.signal = signal;
	}

	// +withActions+ false: a clean or empty result, which only shows the disclaimer.
	build(state, withActions) {
		this.state = state;
		const footer = element("div", {
			className: "reveal-footer compliance-review-footer",
		});
		footer.append(
			element("p", {
				className: "compliance-review-disclaimer",
				text: this.texts.disclaimer,
			}),
		);
		if (!withActions || (this.editable && this.collected)) return footer;

		if (this.editable && this.onApply) {
			this.applyButton = iconButton(
				"button success compliance-review-apply",
				"fa-check",
				this.texts.apply,
			);
			this.applyButton.addEventListener(
				"click",
				() => {
					if (state.changed) this.onApply(state.finalValue, state);
				},
				{ signal: this.signal },
			);
			footer.append(this.applyButton);
		} else {
			this.copyButton = iconButton(
				"button hollow compliance-review-copy",
				"fa-clipboard",
				this.texts.copy,
			);
			this.copyStatus = element("span", {
				className: "compliance-review-copy-status",
				attributes: { role: "status" },
			});
			this.copyButton.addEventListener("click", () => this.copy(), {
				signal: this.signal,
			});
			footer.append(this.copyButton, this.copyStatus);
		}
		return footer;
	}

	// Follows a change of selection or final text.
	update() {
		if (this.applyButton) this.applyButton.disabled = !this.state.changed;
		if (this.copyButton) {
			this.copyButton.disabled = !this.state.finalValue.trim();
			this.copyStatus.textContent = "";
		}
	}

	// A rich final value goes to the clipboard as HTML and as text, so pasting into a source
	// system's plain field does not show the tags.
	async copy() {
		const value = this.state.finalValue;
		if (!value.trim()) return;

		const copied = this.rich
			? await writeToClipboard(plainText(value), value)
			: await writeToClipboard(value);
		this.copyStatus.textContent = copied
			? this.texts.copied
			: this.texts.copy_failed;
	}
}

// One line per block, <br> as a line break. DOMParser runs no scripts.
export function plainText(html) {
	const doc = new DOMParser().parseFromString(html, "text/html");
	for (const br of doc.querySelectorAll("br")) br.replaceWith("\n");
	for (const block of doc.querySelectorAll("p, li, h1, h2, h3, h4, h5, h6"))
		block.append("\n");
	return doc.body.textContent.replace(/\n+$/, "");
}
