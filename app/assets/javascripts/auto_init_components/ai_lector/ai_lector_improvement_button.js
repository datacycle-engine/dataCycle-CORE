import escapeHtml from "lodash/escape";
import AiLectorImprovementModals from "../../components/ai_lector_improvement_modals.js";
import DcStickyBar from "../../components/dc_sticky_bar.js";
import { improvementRequestOptions } from "../../helpers/ai_lector_request_options.js";
import { derivedBlockFields } from "../../helpers/derived_block_fields.js";
import { diffColumns } from "../../helpers/diff_columns.js";
import { sanitizeHtml } from "../../helpers/sanitize_html.js";
import StateMachine from "../../helpers/state_machine.js";
import AiLectorTipButton from "./ai_lector_tip_button.js";

export default class AiLectorImprovementButton extends AiLectorTipButton {
	static selector = ".ai-lector-improvement-button";
	static className = "ai-lector-improvement-button";
	static lazy = true;

	constructor(item) {
		super(item);

		this.contentId = this.item.dataset.contentId;
		this.promptType = this.item.dataset.promptType;
		this.label = this.formElement.dataset.label;
		// attribute values of the new block an improvement writes its text into, e.g. { name: "Teaser" }
		this.newBlock = JSON.parse(this.item.dataset.newBlock || "null");
		// the keywords or target group of the context step, sent again with every refinement
		this.userContext = "";
		// what the editor asks to change in a refinement ("Verfeinern")
		this.feedback = "";
		this.tooltip = null;
		this.selectedProperties = [];
		this.contextOverlayId = `${this.identifier}-context-overlay`;
		this.contextModal = document.getElementById(this.contextOverlayId);
		this.diffOverlayId = `${this.identifier}-diff-overlay`;
		this.diffModal = document.getElementById(this.diffOverlayId);
		this.finetuneOverlayId = `${this.identifier}-finetune-overlay`;
		this.finetuneModal = document.getElementById(this.finetuneOverlayId);

		this.setupOverlays();
	}

	createStateMachine() {
		return new StateMachine({
			initialState: "idle",
			idle: {
				transitions: {
					load: {
						target: "loadingContext",
						action: () => this.submitContext(),
					},
					showContext: "context",
				},
				actions: {
					onEnter: () => this.reset(),
				},
			},
			context: {
				transitions: {
					load: {
						target: "loadingContext",
						action: () => this.submitContext(),
					},
					reset: "idle",
				},
				actions: {
					onEnter: () => this.showModal(this.contextModal),
					onExit: () => this.hideModal(this.contextModal),
				},
			},
			loadingContext: {
				transitions: {
					finish: "showDiff",
					error: {
						target: "error",
						action: () => this.hideModal(this.diffModal),
					},
					reset: {
						target: "idle",
						action: () => this.hideModal(this.diffModal),
					},
				},
				actions: {
					onEnter: () => this.showDiffLoadingOverlay(),
				},
			},
			showDiff: {
				transitions: {
					finetune: "finetuning",
					accept: {
						target: "idle",
						action: () => this.hideModal(this.diffModal),
					},
					error: "error",
					reset: {
						target: "idle",
						action: () => this.hideModal(this.diffModal),
					},
				},
				actions: {
					onEnter: () => this.showDiffOverlay(),
				},
			},
			finetuning: {
				transitions: {
					load: {
						target: "loadingContext",
						action: () => this.submitContext(),
					},
					reset: "showDiff",
				},
				actions: {
					onEnter: () => this.showModal(this.finetuneModal),
					onExit: () => this.hideModal(this.finetuneModal),
				},
			},
			error: {
				transitions: {
					reset: "idle",
				},
				actions: {
					onEnter: (error, cssClass, key) =>
						this.renderError(error, cssClass, key),
				},
			},
		});
	}

	loadHandler(event) {
		event.preventDefault();

		if (this.contextModal) this.state.transition("showContext");
		else this.state.transition("load");
	}

	async dataHandler(event) {
		event.preventDefault();

		const data = event.detail;
		if (this.streamId !== data.stream_id) return;

		if (data?.error) return this.showError([data.error]);
		if (data?.warning)
			return this.showError([data.warning, "info", "warnings"]);
		if (!data?.finished) return;

		// A rich field's answer is markup from the model: sanitized once here, the comparison, the field
		// and a new block all get the same text. A plain field's answer is text and is escaped for display.
		const answer = data.data || "";
		this.newContent = this.richText() ? sanitizeHtml(answer) : answer;
		// an answer without text has nothing to accept: taken over, it would empty the field
		if (this.newContent.trim()) this.state.transition("finish");
		else this.showError([null, "info", "warnings"]);
	}

	// a text_editor keeps its value in a hidden field, a plain field in its input
	richText() {
		return this.valueField.type === "hidden";
	}

	// Shows the message, then returns to idle so the button works again. The "error" transition
	// closes the diff modal while it runs, so closeModalHandler cannot reset it; the reset waits for
	// it, as in AiLectorTipButton#dataHandler.
	async showError(enter) {
		await this.state.transition("error", { enter });
		this.state.transition("reset");
	}

	async showDiffOverlay() {
		this.streamId = null;
		DataCycle.enableElement(this.diffForm);
		this.diffContainer.classList.remove("ellipsis-loading");

		if (!this.newContent.trim()) return;

		// A plain field's text is text, not markup: "<img onerror=…>" in it or in the answer is shown.
		const rich = this.richText();
		const original = rich
			? this.originalContent
			: escapeHtml(this.originalContent);
		const changed = rich ? this.newContent : escapeHtml(this.newContent);

		// a new block leaves the text it was made from as it is: nothing to compare
		if (this.newBlockSource()) this.diffContainer.innerHTML = changed;
		else
			this.diffContainer.innerHTML = diffColumns(original, changed, {
				before: await I18n.translate("feature.ai_lector.diff.current"),
				after: await I18n.translate("feature.ai_lector.diff.proposed"),
			});
	}

	// The item of an embedded list the field sits in, where the improvement writes a new block; an
	// object attribute's .content-object-item belongs to no list, so its text is replaced instead.
	newBlockSource() {
		const item =
			this.newBlock && this.formElement.closest(".content-object-item");

		return item?.parentElement?.classList.contains("embedded-object")
			? item
			: null;
	}

	// Asks the item's list for a copy of +source+ that carries the new text in this field and the
	// configured values in its sibling fields (EmbeddedCopyActions#insertDerived), and resolves to
	// whether it arrived: false for a failed render, which shows its error in a callout, and for a
	// list that does not take the copy (a full one says so in a modal).
	insertAsNewBlock(source) {
		const detail = {
			source,
			fields: derivedBlockFields(this.key, this.newContent, this.newBlock),
		};
		$(source.parentElement).trigger("dc:embedded:insertDerived", detail);

		return (detail.inserted ?? Promise.resolve(false)).catch(() => false);
	}

	// A new block closes the dialog only once it is there: when its render fails (a 422, the network),
	// the text stays in the dialog to accept again instead of being lost with it. The dialog was open
	// while the block rendered, and closing it restores the scroll position it opened at, so the new
	// block is scrolled to once the dialog has closed. Cancelling stays possible while the block
	// renders, so a hanging request does not lock the dialog; an insert already sent still completes
	// and its block arrives below the source, only without the scroll.
	async acceptHandler(event) {
		event.preventDefault();
		event.stopImmediatePropagation();
		if (this.state.value !== "showDiff" || this.state.inTransition) return;

		const source = this.newBlockSource();
		if (!source) {
			this.setValue(this.newContent);
			this.state.transition("accept");
			return;
		}

		const text = this.newContent;
		DataCycle.disableElement(this.diffForm);
		const inserted = await this.insertAsNewBlock(source);
		// closed meanwhile, or another answer since: the reset that came with it re-enabled the form
		if (this.state.value !== "showDiff" || this.newContent !== text) return;
		if (!inserted) {
			DataCycle.enableElement(this.diffForm);
			return;
		}

		$(this.diffModal).one("closed.zf.reveal", () =>
			DcStickyBar.scrollIntoViewWithStickyOffset(source.nextElementSibling),
		);
		this.state.transition("accept");
	}

	async submitFeedbackHandler(event) {
		event.preventDefault();
		event.stopImmediatePropagation();

		const textarea = this.finetuneModal.querySelector(
			".ai-lector-feedback-textarea",
		);

		this.feedback = textarea.value.trim();
		this.state.transition("load");
	}

	finetuneHandler(event) {
		event.preventDefault();
		event.stopImmediatePropagation();
		this.state.transition("finetune");
	}

	requestBody() {
		return Object.assign({}, super.requestBody(), {
			content_id: this.contentId,
		});
	}

	submitContextHandler(event) {
		event.preventDefault();
		event.stopImmediatePropagation();

		// Free-text improvements render a textarea; targeting improvements render a
		// classification <select> instead. Both expose the chosen context via .value.
		const contextField = this.contextModal.querySelector(
			".ai-lector-context-textarea, .ai-lector-context-select",
		);
		const value = contextField?.value?.trim() ?? "";

		// Required fields (the targeting classification pickers) must not submit
		// empty. Native form validation normally blocks the submit before we get
		// here; this guard also covers the case where that validation is bypassed.
		if (contextField?.required && !value) {
			contextField.reportValidity?.();
			return;
		}

		this.userContext = value;
		this.state.transition("load");
	}

	contextOptions() {
		return improvementRequestOptions(this.state.value, {
			userContext: this.userContext,
			feedback: this.feedback,
			previousResponse: this.newContent,
		});
	}

	reset() {
		super.reset();
		this.userContext = "";
		this.feedback = "";
	}

	async submitContext() {
		this.originalContent = this.getValue();
		const contextOptions = this.contextOptions();
		this.newContent = "";

		return this.sendQuery(contextOptions);
	}
}

Object.assign(AiLectorImprovementButton.prototype, AiLectorImprovementModals);
