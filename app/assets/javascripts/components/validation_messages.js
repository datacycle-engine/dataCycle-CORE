import { rejectedEnclosingItems } from "./../helpers/rejected_embedded_items";

// The messages a validation leaves in a form: on its fields, on embedded items their slot no
// longer takes, and in the submit button's tooltip, which lists all of them.
class ValidationMessages {
	constructor($form, $submitButton) {
		this.$form = $form;
		this.$submitButton = $submitButton;
	}
	submitButtonTooltip() {
		return $(`<div>${this.$submitButton.attr("data-dc-tooltip")}</div>`);
	}
	storeSubmitButtonTooltip($tooltip) {
		this.$submitButton.attr("data-dc-tooltip", $tooltip.html());
	}
	tooltipError(key, type = "error") {
		return $(
			`<span class="tooltip-${type}" data-attribute-key="${key}"></span>`,
		);
	}
	singleError(key, type = "error") {
		return $(
			`<span class="single_${type}" data-attribute-key="${key}"><i class="fa fa-times close-${type}" aria-hidden="true"></i></span></span>`,
		);
	}
	async renderErrorMessage(data, element, type = "error", itemClass = "alert") {
		const labelFor = $(element).find("label").attr("for");
		const completeKey = $(element).data("key");
		const messages = Object.entries(data[`${type}s`] || {})
			.filter(
				([key]) =>
					completeKey?.match(new RegExp(key, "i")) ||
					labelFor?.match(new RegExp(key, "i")),
			)
			.map(([_key, message]) =>
				Array.isArray(message) ? message.join("<br>") : message,
			);

		return this.renderMessages(
			messages,
			completeKey,
			$(element).data("label"),
			type,
			itemClass,
		);
	}
	async renderMessages(
		messages,
		key,
		label,
		type = "error",
		itemClass = "alert",
	) {
		if (!messages.length) return $();

		const labelText =
			label || (await I18n.translate(`frontend.validate.${type}`));
		const $tooltipError = this.tooltipError(key, type);
		const $singleError = this.singleError(key, type);

		for (const message of messages) {
			$tooltipError.append(`<b>${labelText}</b><br>${message}<br>`);
			$singleError.append(`<b>${labelText}</b> ${message}<br>`);
		}

		if (this.$form.hasClass("edit-content-form")) {
			const $activeTooltipHtml = this.submitButtonTooltip();

			$activeTooltipHtml
				.find(`.tooltip-${type}[data-attribute-key="${key}"]`)
				.remove();
			$activeTooltipHtml.append($tooltipError);
			this.$submitButton.addClass(itemClass);
			this.storeSubmitButtonTooltip($activeTooltipHtml);
		}

		return $singleError;
	}
	removeEmbeddedItemMessages(item) {
		const $activeTooltipHtml = this.submitButtonTooltip();

		$(item).children(".single_error, .single_warning").remove();
		$activeTooltipHtml.find(`[data-attribute-key="${item.id}"]`).remove();
		if (!$activeTooltipHtml.find(".tooltip-error").length)
			this.$submitButton.removeClass("alert");
		if (!$activeTooltipHtml.find(".tooltip-warning").length)
			this.$submitButton.removeClass("warning");
		this.storeSubmitButtonTooltip($activeTooltipHtml);
	}
	removeSubmitButtonErrors(item, type = "error", itemClass = "alert") {
		const $activeTooltipHtml = this.submitButtonTooltip();

		if (item) {
			const translationLocale = attributeLocale(item);
			$activeTooltipHtml
				.find(`[data-attribute-key="${$(item).data("key")}"]`)
				.remove();
			if (!$activeTooltipHtml.find(`.tooltip-${type}`).length)
				this.$submitButton.removeClass(itemClass);

			if (
				translationLocale &&
				!$activeTooltipHtml.find(
					`.tooltip-${type}[data-attribute-key*="[translations][${translationLocale}]"]`,
				).length
			)
				this.$form.trigger("dc:form:removeValidationError", {
					locale: translationLocale,
					type: type,
				});
		} else {
			this.$form.trigger("dc:form:removeValidationError", { type: type });
			this.$submitButton.removeClass(itemClass);
			$activeTooltipHtml.find(`.tooltip-${type}`).remove();
		}

		this.storeSubmitButtonTooltip($activeTooltipHtml);
	}
	resetField(validationContainer) {
		$(validationContainer).children(".single_error").remove();
		$(validationContainer).removeClass("has-error");
		$(validationContainer).children(".single_warning").remove();
		$(validationContainer).removeClass("has-warning");

		this.removeSubmitButtonErrors(validationContainer, "error", "alert");
		this.removeSubmitButtonErrors(validationContainer, "warning", "warning");

		for (const { item } of rejectedEnclosingItems(validationContainer))
			this.removeEmbeddedItemMessages(item);
	}
	async showMessage(data, element, locale, type = "error", bClass = "alert") {
		this.$form.trigger("dc:form:validationError", {
			locale: locale,
			type: type,
		});

		const fieldMessages = { ...data[`${type}s`] };
		const rejected = rejectedEnclosingItems(element).find(
			({ slotName }) => slotName in fieldMessages,
		);

		if (rejected) {
			const message = fieldMessages[rejected.slotName];
			delete fieldMessages[rejected.slotName];

			await this.showOnEmbeddedItem(
				rejected,
				Array.isArray(message) ? message.join("<br>") : message,
				type,
				bClass,
			);
		}

		if (!Object.keys(fieldMessages).length) return;

		$(element)
			.append(
				await this.renderErrorMessage(
					{ [`${type}s`]: fieldMessages },
					element,
					type,
					bClass,
				),
			)
			.addClass(`has-${type}`);
	}
	// On the item itself, or, for one the slot has not loaded yet (a hidden placeholder past its
	// first page), above the slot's "load all" link.
	async showOnEmbeddedItem(
		{ item, slot },
		message,
		type = "error",
		bClass = "alert",
	) {
		const $message = await this.renderMessages(
			[message],
			item.id,
			slot.dataset.label,
			type,
			bClass,
		);
		const loadAllLink = slot.querySelector(
			":scope > .load-more-linked-contents",
		);

		$message.addClass("embedded-item-message");
		$(slot).find(`.single_${type}[data-attribute-key="${item.id}"]`).remove();
		if (!item.classList.contains("hidden")) $(item).append($message);
		else if (loadAllLink) $(loadAllLink).before($message);
		else $(slot).append($message);

		return $message[0];
	}
	removeAllEmbeddedItemMessages() {
		this.$form.find(".embedded-item-message").remove();
	}
	// The message the validator would send for an item its slot no longer takes, naming the template
	// as the item's header and the validator do.
	async showRejectedItem(rejected) {
		const templateLabel = await I18n.translate(
			`template_names.${rejected.template}`,
			{ default: rejected.template },
		);
		const message = await I18n.translate(
			"validation.errors.template_not_allowed",
			{ template: templateLabel },
		);
		const element = await this.showOnEmbeddedItem(rejected, message);

		return { message, element };
	}
	async addSubmitButtonServerError(message) {
		const $tooltipError = this.tooltipError("server_error").append(
			`<b>${await I18n.translate("frontend.validate.error")}</b><br>${message}<br>`,
		);
		const $activeTooltipHtml = this.submitButtonTooltip();

		$activeTooltipHtml.find('[data-attribute-key="server_error"]').remove();
		$activeTooltipHtml.append($tooltipError);
		this.$submitButton.addClass("alert");
		this.storeSubmitButtonTooltip($activeTooltipHtml);
	}
}

export function attributeLocale(validationContainer) {
	const key = $(validationContainer).data("key");

	if (!key) return;

	return (
		key.includes("[translations]") &&
		key.match(/\[translations\]\[([-a-zA-Z]+)\]/)[1]
	);
}

export default ValidationMessages;
