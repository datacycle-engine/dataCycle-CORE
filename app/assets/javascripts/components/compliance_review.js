import {
	element,
	findingDetails,
	iconButton,
} from "../helpers/compliance_review_dom.js";
import ComplianceReviewState, {
	escapeText,
} from "../helpers/compliance_review_state.js";
import { diffColumns } from "../helpers/diff_columns.js";
import { sanitizeHtml } from "../helpers/sanitize_html";
import ComplianceFinalEditor from "./compliance_final_editor.js";
import ComplianceReviewFooter from "./compliance_review_footer.js";
import ComplianceReviewTabs from "./compliance_review_tabs.js";

const T = "feature.compliance_pixie.review";
let uniqueId = 0;

// The review of one checked field, shared by the field wand and the content check: findings with
// their marked text, a read-only diff and an editable final text. It never touches the field's
// own editor; the adapter that mounted it decides what applying means (onApply), or collects the
// final value itself (actions: false, onChange). A read-only field selects the same way, into a
// final text that the footer offers for copying instead.
//
// Model strings reach the DOM only as textContent. The two HTML sources are the server's
// sanitized original/marked value and text the state escaped; a manual rich edit is passed
// through sanitizeHtml before the diff renders it.
export default class ComplianceReview {
	constructor(
		container,
		result,
		{ onApply, onChange, title = "", actions = true } = {},
	) {
		this.container = container;
		this.result = result;
		this.onApply = onApply;
		// told after every change of selection or final text, however the reviewer made it
		this.onChange = onChange;
		this.title = title;
		// false: the content check collects every field's final value and applies them together
		this.actions = actions;
		this.id = `compliance-review-${++uniqueId}`;
		this.rich = result.editor_kind === "rich_text";
		this.editable = !!result.editable;
		this.state = new ComplianceReviewState({
			markedHtml: result.marked_html,
			findings: result.findings || [],
			editorKind: result.editor_kind,
		});
		this.abort = new AbortController();
	}

	async render() {
		this.texts = await this.translations();
		this.footer = new ComplianceReviewFooter({
			texts: this.texts,
			rich: this.rich,
			editable: this.editable,
			collected: !this.actions,
			onApply: this.onApply,
			signal: this.abort.signal,
		});
		this.container.replaceChildren(this.build());
		this.refresh();
		return this;
	}

	// Removes listeners and markup; Quill 1.x has no destroy, its instance goes with its element.
	destroy() {
		this.abort.abort();
		this.container.replaceChildren();
	}

	async translations() {
		const keys = [
			"tabs.findings",
			"tabs.diff",
			"tabs.final",
			"select_all",
			"diff.current",
			"reset",
			"apply",
			"copy",
			"copy_failed",
			"disclaimer",
			"clean",
			"empty",
			"needs_evidence",
			"rule",
			"suggestion",
			"remove",
			"manual_only",
			"frozen",
			"read_only",
			"read_only_source",
			"manual_reasons.not_found",
			"manual_reasons.cross_node",
			"manual_reasons.overlap",
			"manual_reasons.protected",
		];
		const values = await Promise.all(
			keys.map((key) =>
				I18n.t(`${T}.${key}`, {
					source: this.result.source_system?.name || "",
				}),
			),
		);
		const texts = Object.fromEntries(
			keys.map((key, index) => [key, values[index]]),
		);
		texts.copied = await I18n.t("actions.copied_to_clipboard");
		return texts;
	}

	on(node, event, handler) {
		node.addEventListener(event, handler, { signal: this.abort.signal });
	}

	build() {
		const root = element("div", { className: "compliance-review" });
		const findings = this.result.findings || [];

		if (this.title)
			root.append(
				element("div", {
					className: "compliance-review-title",
					text: this.title,
				}),
			);

		if (!this.editable)
			root.append(
				element("div", {
					className: "callout warning compliance-review-read-only",
					text: this.result.source_system?.name
						? this.texts.read_only_source
						: this.texts.read_only,
				}),
			);

		if (findings.length === 0) {
			root.append(
				element("div", {
					className: "callout success compliance-review-clean",
					text:
						this.result.state === "empty" ? this.texts.empty : this.texts.clean,
				}),
				this.footer.build(this.state, false),
			);
			return root;
		}

		this.tabs = new ComplianceReviewTabs(this.id, {
			labels: Object.fromEntries(
				["findings", "diff", "final"].map((name) => [
					name,
					this.texts[`tabs.${name}`],
				]),
			),
			signal: this.abort.signal,
			onShow: (name) => {
				if (name === "final") this.editor.mount(this.state.finalValue);
			},
		});
		root.append(
			this.tabs.list(),
			this.tabs.content([
				this.findingsPanel(),
				this.diffPanel(),
				this.finalPanel(),
			]),
			this.footer.build(this.state, true),
		);
		this.tabs.show("findings");
		return root;
	}

	findingsPanel() {
		this.marked = element("div", {
			className: `compliance-review-marked${this.rich ? "" : " plain"}`,
		});
		// server-sanitized value with server-issued markers (plain strings arrive escaped)
		this.marked.innerHTML = this.result.marked_html;

		this.selectAllButton = iconButton(
			"button hollow compliance-review-select-all",
			"fa-check-square-o",
			this.texts.select_all,
		);
		this.on(this.selectAllButton, "click", () => {
			if (this.state.selectAll()) this.refresh(true);
		});

		this.frozenNotice = element("p", {
			className: "compliance-review-frozen",
			text: this.texts.frozen,
		});

		const list = element("ol", {
			className: "compliance-review-findings no-bullet",
		});
		this.checkboxes = {};
		for (const finding of this.result.findings)
			list.append(this.findingItem(finding));

		return this.tabs.panel("findings", [
			this.frozenNotice,
			this.marked,
			list,
			this.selectAllButton,
		]);
	}

	findingItem(finding) {
		const item = element("li", {
			className: "compliance-review-finding",
			attributes: { "data-finding": finding.id },
		});
		const header = element("label", {
			className: "compliance-review-finding-quote",
		});

		if (finding.selectable) {
			const checkbox = element("input", {
				attributes: { type: "checkbox", id: `${this.id}-${finding.id}` },
			});
			this.on(checkbox, "change", () => {
				if (this.state.toggle(finding.id)) this.refresh(true);
			});
			this.checkboxes[finding.id] = checkbox;
			header.setAttribute("for", checkbox.id);
			header.append(checkbox);
		}
		header.append(element("q", { text: finding.quote }));
		item.append(header);

		item.append(...findingDetails(finding, this.texts));

		return item;
	}

	diffPanel() {
		this.diff = element("div", {
			className: "compliance-review-diff ai-lector-diff-content",
		});
		return this.tabs.panel("diff", [this.diff]);
	}

	finalPanel() {
		this.resetButton = iconButton(
			"button hollow compliance-review-reset",
			"fa-undo",
			this.texts.reset,
		);
		this.on(this.resetButton, "click", () => {
			this.state.reset();
			this.editor.write(this.state.finalValue);
			this.refresh();
		});

		const host = element("div", { className: "compliance-review-editor" });
		this.editor = new ComplianceFinalEditor(host, {
			rich: this.rich,
			size: this.result.editor_size,
			labelledBy: `${this.id}-tab-final`,
			signal: this.abort.signal,
			onEdit: (value) => {
				this.state.editManually(value);
				this.refresh();
			},
		});
		return this.tabs.panel("final", [host, this.resetButton]);
	}

	diffSource(value) {
		return this.rich ? sanitizeHtml(value) : escapeText(value);
	}

	// Re-derives everything visible from the state; +regenerate+ also rewrites the final editor.
	refresh(regenerate = false) {
		if (!this.result.findings?.length) return;

		const frozen = this.state.frozen;
		for (const [id, checkbox] of Object.entries(this.checkboxes)) {
			checkbox.checked = this.state.isSelected(id);
			checkbox.disabled = frozen;
		}
		for (const marker of this.marked.querySelectorAll(".dc-compliance-finding"))
			marker.classList.toggle(
				"selected",
				this.state.isSelected(marker.dataset.finding),
			);
		this.selectAllButton.disabled = frozen;
		this.frozenNotice.hidden = !frozen;
		this.resetButton.hidden = !frozen;

		if (regenerate) this.editor.write(this.state.finalValue);

		// both sides are sanitized or escaped above; the diff only adds <ins>/<del>
		this.diff.innerHTML = diffColumns(
			this.diffSource(this.state.originalValue),
			this.diffSource(this.state.finalValue),
			{ before: this.texts["diff.current"], after: this.texts["tabs.final"] },
		);

		this.footer.update();
		this.onChange?.(this.state);
	}
}
