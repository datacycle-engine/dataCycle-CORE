import QuillHelpers from "./quill_helpers.js";

// The value of a text attribute's form field, rich or plain, as the pixies read and replace it.
// A rich editor's hidden field is brought up to date before it is read.
export function readFieldValue(formElement, valueField) {
	if (valueField.type === "hidden") QuillHelpers.updateEditors(formElement);
	return valueField.value;
}

// The import pastes into a rich editor; updateEditors copies it into the hidden field and fires
// the change event the form's validators and change listeners wait for.
export function writeFieldValue(formElement, valueField, value) {
	if (valueField.type === "hidden") {
		const editor = formElement.querySelector(".quill-editor");
		$(editor).trigger("dc:import:data", { force: true, value });
		QuillHelpers.updateEditors(formElement, true);
	} else {
		valueField.value = value;
		$(valueField).trigger("input").trigger("change");
	}
}
