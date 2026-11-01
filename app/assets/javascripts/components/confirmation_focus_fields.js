import domElementHelpers from "../helpers/dom_element_helpers";

// "Felder hervorheben": hovering the link in a confirmation lifts the field it names above the modal,
// and closing the modal puts every lifted field back. Mixed into ConfirmationModal.prototype.
const ConfirmationFocusFields = {
	/**
	 * Puts back every highlighted field. Closing removes the hovered link without a mouseleave -- Esc,
	 * or the close button reached by keyboard -- and a field left highlighted keeps the upload mask's
	 * editform lifted and hidden until a reload (#47881).
	 */
	_releaseFocusedFields() {
		this.focusActive = false;

		for (const field of document.querySelectorAll(".dc-focus-field"))
			this._hideSpecificField(field);
	},
	focusSpecificFields(event) {
		const fieldId = event.currentTarget.dataset.fieldId;
		if (!fieldId) return;

		// read by the frame _showSpecificField waits for: a leave that arrives before it must win
		this.focusActive = event.type === "mouseenter";

		const elements = document.querySelectorAll(`[data-focus-id="${fieldId}"]`);
		const elementMethod =
			event.type === "mouseenter"
				? this._showSpecificField
				: this._hideSpecificField;
		const overlayRect = this.overlay.getBoundingClientRect();
		const fieldOffset = overlayRect.top + overlayRect.height + 20;

		for (let i = 0; i < elements.length; ++i) {
			elementMethod.call(
				this,
				elements[i],
				fieldOffset,
				elements.length > 1,
				i,
			);
		}
	},
	_showAncestors(ancestors) {
		for (let i = 0; i < ancestors.length; ++i) {
			const field = ancestors[i];
			if (domElementHelpers.isVisible(field)) continue;

			if (field.style.display)
				field.dataset.oldDisplayValue = field.style.display;
			field.classList.add("dc-focus-show-ancestor");
			field.style.display = "block";
		}
	},
	_hideAncestors(ancestors) {
		for (let i = 0; i < ancestors.length; ++i) {
			const field = ancestors[i];
			if (
				!(
					domElementHelpers.isVisible(field) &&
					field.classList.contains("dc-focus-show-ancestor")
				)
			)
				continue;

			field.classList.remove("dc-focus-show-ancestor");
			if (field.dataset.oldDisplayValue)
				field.style.display = field.dataset.oldDisplayValue;
			else if (field.style.display) field.style.removeProperty("display");
		}
	},
	/**
	 * Lifts the reveal the field sits in (the upload mask's editform) above this modal's overlay for
	 * as long as the field is shown (#47881); .dc-focus-overlay in _develop.scss says why and how.
	 *
	 * @param {HTMLElement} field
	 * @param {boolean} lifted whether the field is being shown or hidden
	 */
	_liftEnclosingOverlay(field, lifted) {
		field
			.closest(".reveal-overlay")
			?.classList.toggle("dc-focus-overlay", lifted);
	},
	_showSpecificField(field, fieldOffset, multiple = true, order = 0) {
		if (field.style.top) field.dataset.oldTopValue = field.style.top;
		if (field.style.opacity)
			field.dataset.oldOpacityValue = field.style.opacity;
		if (field.style.left) field.dataset.oldLeftValue = field.style.left;

		field.style.opacity = 0;

		window.requestAnimationFrame(() => {
			if (!this.focusActive) {
				field.style.removeProperty("opacity");
				return;
			}

			const ancestors = domElementHelpers.findAncestors(
				field,
				domElementHelpers.isHidden,
			);
			this._showAncestors(ancestors.reverse());
			this._liftEnclosingOverlay(field, true);

			field.classList.add("dc-focus-field");
			field.style.top = `${fieldOffset}px`;
			const fieldRect = field.getBoundingClientRect();
			this.addPlaceholder(field, fieldRect.height);

			if (!multiple) field.style.left = `calc(50% - ${fieldRect.width}px / 2)`;
			else field.style.left = order === 0 ? "1.5rem" : "calc(50% + 1.5rem)";
		});

		window.requestAnimationFrame(() => {
			if (this.focusActive) field.style.opacity = 1;
		});
	},
	_hideSpecificField(field, _fieldOffset, _multiple = true, _order = 0) {
		if (!field.classList.contains("dc-focus-field")) return;

		field.style.opacity = 0;

		setTimeout(() => {
			const ancestors = domElementHelpers.findAncestors(field, (e) =>
				e.classList.contains("dc-focus-show-ancestor"),
			);
			this._hideAncestors(ancestors);
			field.style.removeProperty("opacity");
			field.style.removeProperty("top");
			field.style.removeProperty("left");
			field.classList.remove("dc-focus-field");
			this._liftEnclosingOverlay(field, false);
			this.removePlaceholder(field);

			if (field.style.oldTopValue) field.style.top = field.dataset.oldTopValue;
			if (field.style.oldOpacityValue)
				field.style.opacity = field.dataset.oldOpacityValue;
			if (field.style.oldLeftValue)
				field.style.left = field.dataset.oldLeftValue;
		}, 100);
	},
	addPlaceholder(field, height) {
		const previous = field.previousElementSibling;
		if (previous?.classList?.contains("dc-focus-field-placeholder")) return;

		const style = window.getComputedStyle(field);

		field.insertAdjacentHTML(
			"beforebegin",
			`<div class="dc-focus-field-placeholder" style="height: ${height}px; margin: ${style.margin};"></div>`,
		);
	},
	removePlaceholder(field) {
		const placeholder = field.previousElementSibling;
		if (placeholder?.classList?.contains("dc-focus-field-placeholder"))
			placeholder.remove();

		if (
			field.previousElementSibling?.classList?.contains(
				"dc-focus-field-placeholder",
			)
		)
			this.removePlaceholder(field);
	},
};

export default ConfirmationFocusFields;
