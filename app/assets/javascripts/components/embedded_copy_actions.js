import get from "lodash/get";
import CalloutHelpers from "../helpers/callout_helpers";
import { applyFields } from "../helpers/derived_block_fields";
import { formDataToObject, getFormData } from "../helpers/dom_element_helpers";
import DcStickyBar from "./dc_sticky_bar";

// Actions that render a second item from an existing record: linking one picked in the object
// browser (Feature::ReusableEmbedded), unlinking a shared one into a copy, duplicating one
// (Feature::DuplicateEmbedded), and a pixie's text as a block of its own (insertDerived).
// Mixed into EmbeddedObject.prototype.
const EmbeddedCopyActions = {
	async selectExisting(_event, data) {
		this.reusableBrowser.querySelector(".object-thumbs").replaceChildren();

		if (!data?.ids?.length) return;

		await this.addItems(data.ids, "existing");

		this.$element.trigger("change");
	},
	// Unlinks a shared embedded from this content: the copy takes its place, the save creates a new
	// record here and leaves the other usages untouched. When the copy does not render, the shared
	// item stays, so the content does not lose the block.
	async unlinkEmbedded(event) {
		event.preventDefault();

		const source = event.currentTarget.closest(".content-object-item");

		if (await this.insertCopyAfter(source)) this.removeObject($(source));
	},
	async duplicateEmbedded(event) {
		event.preventDefault();

		if (this.isFull()) return this.maxReachedModal();

		const copied = await this.insertCopyAfter(
			event.currentTarget.closest(".content-object-item"),
		);
		if (copied) this.$element.trigger("change");
	},
	// A pixie's text as a new item below the item it was made from, which keeps its own text (the
	// targetingPixie's teaser, #47876): a copy of that item whose +fields+, form field names inside
	// it mapped to values, carry the pixie's values, e.g.
	// { "thing[datahash][additional_information][0][datahash][name]": "Teaser", … }.
	// It sets +data.inserted+ to a promise of whether the item arrived, so the pixie's dialog can keep
	// its text when the render fails; a list that does not take the copy (read-only, full, another
	// list's item) leaves it unset.
	insertDerived(event, data) {
		event.stopPropagation();

		const source = data?.source;
		if (!this.write || source?.parentElement !== this.element) return;
		if (this.isFull()) return this.maxReachedModal();

		data.inserted = this.insertCopyAfter(source, data.fields).then(
			(inserted) => {
				if (inserted) this.$element.trigger("change");
				return inserted;
			},
		);
	},
	// What the copy is rendered from: the form's own fields once the item's editors are loaded
	// (unsaved edits and unsaved items included), the saved record while the item is still
	// collapsed and its fields are not on the page yet. +fields+ replace values of the form's.
	copySource(source, fields = {}) {
		if (
			source.querySelector(
				":scope > .embedded-properties.remote-render:not(.remote-rendered)",
			)
		)
			return { object_ids: [source.dataset.id] };

		const prefix = `${this.key}[${source.dataset.index}]`;
		const copyData = applyFields(
			get(formDataToObject(getFormData(source)), prefix),
			prefix,
			fields,
		);

		return {
			embedded_template: source.querySelector(
				":scope > input.embedded-template",
			)?.value,
			copy_data: copyData,
		};
	},
	// Renders a split-view copy of the item right below it and resolves to whether it did; a failed
	// render shows its error in a callout. The copy carries no hidden [id] field, so it also drops
	// the source's data-id: this.ids and data-excluded describe the records the form links, and a
	// copy is not one of them.
	async insertCopyAfter(source, fields = {}) {
		this.parent.classList.add("loading-embedded");

		try {
			const data = await this.requestEmbeddedHtml({
				index: this.index++,
				duplicated_content: true,
				...this.copySource(source, fields),
			});

			// empty once another editor removed the record meanwhile
			if (!data?.html)
				throw new Error(`no copy rendered for ${source.dataset.id}`);

			source.insertAdjacentHTML("afterend", data.html);
			const copy = source.nextElementSibling;
			copy.removeAttribute("data-id");

			this.update();
			DcStickyBar.scrollIntoViewWithStickyOffset(copy);

			return true;
		} catch (error) {
			CalloutHelpers.show(
				error.responseBody?.error ||
					(await I18n.translate("frontend.remote_render.error")),
				"alert",
			);

			return false;
		} finally {
			this.parent.classList.remove("loading-embedded");
		}
	},
};

export default EmbeddedCopyActions;
