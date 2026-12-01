import {
	openComplianceModal,
	removeComplianceModal,
	showComplianceMessage,
} from "../components/compliance_pixie_modal.js";
import ComplianceReview from "../components/compliance_review";
import { complianceFieldDescriptor } from "../helpers/compliance_field_descriptor.js";
import {
	readFieldValue,
	writeFieldValue,
} from "../helpers/form_field_value.js";

// One check entry in a text attribute's pixie wand: checks the editor's current, possibly unsaved
// value and opens the shared review. Applying writes the final text into the editor through the
// import every other pixie uses; the form is saved, as always, only by the user.
export default class CompliancePixieCheckButton {
	static selector = ".compliance-pixie-check-button";
	static className = "dcjs-compliance-pixie-check-button";

	constructor(element) {
		this.element = element;
		this.formElement = element.closest(".form-element");
		this.form = element.closest("form");
		this.key = element.dataset.key;
		this.valueField = this.formElement?.querySelector(
			`[name="${CSS.escape(this.key)}"]`,
		);
		this.requestId = 0;

		this.element.addEventListener("click", this.check.bind(this));
	}

	getValue() {
		return readFieldValue(this.formElement, this.valueField);
	}

	setValue(value) {
		writeFieldValue(this.formElement, this.valueField, value);
	}

	identity(itemPrefix) {
		const value = (name) =>
			this.form?.querySelector(
				`[name="${CSS.escape(`${itemPrefix}[${name}]`)}"]`,
			)?.value;

		return { id: value("id"), template_name: value("template_name") };
	}

	// A new form's creatable scope (its hidden "scope", e.g. backend), which the server asks
	// :create with for an unsaved content.
	createScope() {
		return this.form?.querySelector('input[name="scope"]')?.value || undefined;
	}

	async check(event) {
		event.preventDefault();
		if (!this.valueField) return;

		const field = complianceFieldDescriptor(this.key, this.identity.bind(this));
		const { thingId, templateName, locale, check, checkUrl } =
			this.element.dataset;
		const requestId = ++this.requestId;
		const closeLabel = await I18n.t("actions.close_overlay");
		if (requestId !== this.requestId) return;
		const modal = this.openModal(closeLabel);

		if (!field)
			return showComplianceMessage(
				modal,
				await I18n.t("feature.compliance_pixie.errors.invalid_field"),
			);

		try {
			// no automatic retry: every resend is another paid model call, and the answer says itself
			// whether retrying makes sense (error.retryable)
			const result = await DataCycle.httpRequest(
				checkUrl,
				{
					method: "POST",
					body: {
						...(thingId
							? { thing_id: thingId }
							: { template_name: templateName, scope: this.createScope() }),
						field,
						locale,
						check,
						text: this.getValue(),
					},
				},
				0,
			);
			// a later click replaced this modal; its answer belongs to nobody
			if (requestId !== this.requestId || !modal.isConnected) return;

			this.review = await new ComplianceReview(
				modal.querySelector(".reveal-body"),
				result,
				{
					onApply: (finalValue) => {
						this.setValue(finalValue);
						$(modal).foundation("close");
					},
				},
			).render();
		} catch (error) {
			if (requestId !== this.requestId || !modal.isConnected) return;

			showComplianceMessage(
				modal,
				error.responseBody?.error?.message ||
					(await I18n.t(
						"feature.compliance_pixie.errors.provider_unavailable",
					)),
			);
		}
	}

	openModal(closeLabel) {
		this.closeModal();
		this.modal = openComplianceModal({
			title: this.element.dataset.checkTitle,
			closeLabel,
			body: '<div class="compliance-review-loading ellipsis-loading"></div>',
			onClosed: (modal) => this.closeModal(modal),
		});
		return this.modal;
	}

	// Closing discards the review and everything chosen in it; nothing reaches the editor.
	closeModal(modal = this.modal) {
		if (!modal) return;
		if (this.modal === modal) {
			this.review?.destroy();
			this.review = null;
			this.modal = null;
		}
		removeComplianceModal(modal);
	}
}
