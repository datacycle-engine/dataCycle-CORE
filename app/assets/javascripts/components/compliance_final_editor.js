import QuillHelpers from "../helpers/quill_helpers.js";

// The editable final text of a compliancePixie review: a textarea for a plain string, a Quill editor
// for rich text. It reports the reviewer's own edits through +onEdit+ and only those; text set by
// write() or by TextEditor's initialization belongs to the review.
//
// A rich edit is taken from Quill's text-change with source "user". Native input would miss most of
// them: Quill 1.3.7 handles Backspace/Delete over a selection, Enter, Ctrl+B/I/U and undo/redo with
// preventDefault, toolbar formats fire no input, and a paste is inserted after its input event.
export default class ComplianceFinalEditor {
	constructor(host, { rich, size, labelledBy, signal, onEdit }) {
		this.host = host;
		this.rich = rich;
		this.size = size || "full";
		this.labelledBy = labelledBy;
		this.signal = signal;
		this.onEdit = onEdit;
	}

	// Created when its tab first opens, so Quill measures a visible element.
	mount(value) {
		if (this.mounted) return;
		this.mounted = true;

		if (!this.rich) {
			this.textarea = document.createElement("textarea");
			this.textarea.rows = 8;
			this.textarea.setAttribute("aria-labelledby", this.labelledBy);
			this.textarea.value = value;
			this.textarea.addEventListener(
				"input",
				() => this.onEdit(this.textarea.value),
				{ signal: this.signal },
			);
			this.host.append(this.textarea);
			return;
		}

		this.hiddenField = document.createElement("input");
		this.hiddenField.type = "hidden";
		this.hiddenField.id = `${this.labelledBy}-value`;
		this.hiddenField.value = value;
		this.quill = document.createElement("div");
		this.quill.className = "quill-editor";
		this.quill.dataset.size = this.size;
		this.quill.dataset.hiddenFieldId = this.hiddenField.id;
		// safe: server-sanitized value with escaped suggestions; TextEditor initializes from it
		this.quill.innerHTML = value;
		this.host.append(this.hiddenField, this.quill);
		this.watchQuill();
	}

	write(value) {
		if (!this.mounted) return;
		if (this.textarea) {
			this.textarea.value = value;
			return;
		}
		this.hiddenField.value = value;
		if (this.quill.classList.contains("ql-container"))
			$(this.quill).trigger("dc:import:data", { force: true, value });
		else this.quill.innerHTML = value;
	}

	// TextEditor builds Quill asynchronously; Quill's constructor marks the container ql-container.
	async watchQuill() {
		const { default: Quill } = await import("quill");
		const attach = () => {
			const quill = Quill.find(this.quill);
			if (!(quill instanceof Quill)) return false;

			quill.on("text-change", (_delta, _old, source) => {
				if (source !== Quill.sources.USER || this.signal.aborted) return;
				QuillHelpers.updateEditors(this.quill);
				this.onEdit(this.hiddenField.value);
			});
			return true;
		};
		if (this.signal.aborted || attach()) return;

		const observer = new MutationObserver(() => {
			if (attach()) observer.disconnect();
		});
		observer.observe(this.quill, {
			attributes: true,
			attributeFilter: ["class"],
		});
		this.signal.addEventListener("abort", () => observer.disconnect());
	}
}
