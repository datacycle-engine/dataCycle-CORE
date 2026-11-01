import escapeHtml from "lodash/escape";
import { missingMetadataLabels } from "../../helpers/upload_readiness";

/**
 * Validates an upload file's metadata against its template: only a file that validated is saved,
 * and one that did not is marked with what is missing (#52687). The outcome stays on the file, as
 * +validating+ and +attributeFieldsValidated+, which is where uploadReadiness reads it.
 */
class MetadataValidation {
	constructor(file) {
		this.file = file;
		this.request = 0;
	}
	/**
	 * Validates the file's metadata. Only the outcome of the latest run counts: default values
	 * arriving and an edit each start one, and an earlier answer landing last would report a state
	 * the form no longer holds.
	 */
	async validate() {
		const run = this.start();
		const hint = await this.hint();

		if (run === this.request) this.finish(hint);
	}
	/**
	 * Marks the file as being validated, until the run this starts is answered: the uploader's save
	 * button waits for it rather than leave the file out of a save it is about to qualify for.
	 *
	 * @return [Number] the run, which only the latest validation's outcome matches
	 */
	start() {
		this.request += 1;
		this.file.validating = true;
		this.file.uploader.updateCreateButton();

		return this.request;
	}
	/**
	 * Takes the outcome of the file's metadata validation: the file becomes ready to save, or its
	 * tile and its copy in the form's header are marked and say why.
	 *
	 * @param hint [String, null] what is missing, as markup; null when the metadata validated
	 */
	finish(hint = null) {
		const file = this.file;

		file.validating = false;
		file.attributeFieldsValidated = !hint;

		const fields = file.fileField.add(file.fileFormField);

		if (hint) {
			fields.removeClass("validated").addClass("missing-metadata");
			file._renderErrorHtml("missing-metadata-hint", hint);
		} else {
			fields
				.removeClass("missing-metadata")
				.addClass("validated")
				.removeAttr("title")
				.find(".missing-metadata-hint")
				.remove();
		}

		file.uploader.updateCreateButton();
	}
	/**
	 * @return [String, null] why the file's metadata does not validate, as markup; null if it does
	 */
	async hint() {
		const file = this.file;
		const uploader = file.uploader;

		if (uploader.showNewForm && !file.attributeFieldValues?.length)
			return I18n.translate("frontend.upload.missing_metadata");

		const formData = new FormData();
		formData.append("template", uploader.templateName);
		formData.append("strict", "1");
		formData.append(`thing[datahash][${uploader.assetKey}]`, file.assetId());

		if (file.attributeFieldValues)
			for (const data of file.attributeFieldValues)
				formData.append(data.name, data.value);

		try {
			const data = await DataCycle.httpRequest("/things/validate", {
				method: "POST",
				body: formData,
			});

			if (!data?.errors || !Object.keys(data.errors).length) return null;

			return this.missingMetadataHint(data.errors);
		} catch (error) {
			return I18n.translate("frontend.upload.validation_failed", {
				status: escapeHtml(error.message),
			});
		}
	}
	/**
	 * Names what the validation found missing. The names come from the template and end up in
	 * markup, so they are escaped here.
	 *
	 * @param validationErrors [Object] the errors of /things/validate, keyed by attribute
	 * @return [String] the hint, as markup
	 */
	async missingMetadataHint(validationErrors) {
		return I18n.translate("frontend.upload.missing_metadata_fields", {
			fields: missingMetadataLabels(validationErrors, this.file.attributeValues)
				.map((name) => escapeHtml(name))
				.join(", "),
		});
	}
}

export default MetadataValidation;
