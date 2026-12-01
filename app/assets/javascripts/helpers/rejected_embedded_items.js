import DomElementHelpers from "./dom_element_helpers";

function isEmbeddedItem(elem) {
	return elem.classList.contains("content-object-item");
}

// The item and its slot when the slot's definition no longer lists the item's template, e.g. a
// Button block in an article that no longer allows Buttons. The template input also sits in the
// hidden placeholders a slot renders for the items past its first page.
function rejection(item) {
	const slot = item.parentElement?.closest(".embedded-object");
	const slotName = slot?.dataset.key?.attributeNameFromKey();
	const template = item.querySelector(
		':scope > input[name$="[template_name]"]',
	)?.value;
	const allowed = DomElementHelpers.parseDataAttribute(
		slot?.dataset.definition,
	)?.template_name;

	if (!item.id || !slotName || !template || !Array.isArray(allowed)) return;
	if (allowed.includes(template)) return;

	return { item, slot, slotName, template };
}

// The rejected items around a form field, outermost first. The validator files that error under
// the slot's name ("content_block"), and stops descending at the first such item, so only the
// outermost one can have reported it.
export function rejectedEnclosingItems(element) {
	return DomElementHelpers.findAncestors(element.parentElement, isEmbeddedItem)
		.reverse()
		.map(rejection)
		.filter(Boolean);
}

// The rejected items a save of the container would send, outermost only, as the validator
// reports them. A block without a validated field never reaches the validate endpoint, so these
// have to be found here. Items of an attribute the user cannot edit are left out, as the form's
// validation leaves out its fields.
export function rejectedItems(container) {
	return Array.from(container.querySelectorAll(".content-object-item"))
		.map(rejection)
		.filter(
			(rejected) =>
				rejected &&
				!rejected.item.closest(".form-element.disabled") &&
				!rejectedEnclosingItems(rejected.item).length,
		);
}
