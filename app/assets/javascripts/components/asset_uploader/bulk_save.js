import cloneDeep from "lodash/cloneDeep";
import CalloutHelpers from "../../helpers/callout_helpers";
import { uploadReadiness } from "../../helpers/upload_readiness";
import ConfirmationModal from "../confirmation_modal";

/**
 * The asset uploader's save: sends the ready files to /things/bulk_create and follows its
 * progress on the BulkCreateChannel. A save may leave files in the dialog (#52687), so the dialog
 * is only finished once none is left, and every save carries the contents saved before it.
 */
class BulkSave {
	constructor(uploader) {
		this.uploader = uploader;
		this.saving = false;
		this.confirmingSave = false;
		this.savedContentIds = [];
		this.overviewPath = null;
		this.channel;
	}
	async subscribe() {
		const cable = await DataCycle.cable;
		this.channel = cable.subscriptions.create(
			{
				channel: "DataCycleCore::BulkCreateChannel",
				overlay_id: this.uploader.overlayId,
			},
			{
				received: (data) => {
					if (data.progress && this.saving) this.advanceProgress(data);
					else if (data.content_ids) this.finishProgress(data);
				},
			},
		);
	}
	advanceProgress(data) {
		this.updateProgressBar(Math.round((data.progress * 100) / data.items));

		if (data.error && data.field_id) {
			const file = this.uploader.fileByFieldId(data.field_id);
			file._renderError(data.error);
			file.fileField.removeClass("creating");
		} else if (!data.error && data.field_id)
			this.uploader.removeFiles(data.field_id);
	}
	/**
	 * Ends a save. Until the dialog is finished, each save's contents go to the linked field in the
	 * object browser, and the server's overview of everything saved so far is kept for the end.
	 *
	 * @param data [Object] the BulkCreateChannel's final message: {created, content_ids,
	 *   redirect_path, error}
	 */
	async finishProgress(data) {
		if (data.created) this.saved(data.content_ids.map((i) => i.field_id));
		else this.uploader.removeFiles(data.content_ids.map((i) => i.field_id));

		const savedIds = data.content_ids.map((i) => i.id);
		this.savedContentIds.push(...savedIds);
		if (data.redirect_path) this.overviewPath = data.redirect_path;

		if (data.created) {
			try {
				const text = await I18n.t("controllers.success.bulk_created", {
					count: data.content_ids?.length || 0,
				});
				CalloutHelpers.show(text, "success");
			} catch (e) {
				console.error(e);
			}
		}

		if (this.inObjectBrowser())
			this.uploader.contentUploaderField
				.closest("form.validation-form")
				.trigger("dc:form:setContentIds", { contentIds: savedIds });

		if (!data.created && data.error) {
			this.resetProgress(data.error);
		}

		if (!this.uploader.files.length) {
			this.finishDialog();
		} else if (this.uploader.reveal.is(":visible")) {
			// sending let go of the page leave warning, and the files left in the dialog still need it
			$(window)
				.off("beforeunload", this.uploader.eventHandlers.pageLeave)
				.on("beforeunload", this.uploader.eventHandlers.pageLeave);
		}
	}
	inObjectBrowser() {
		const field = this.uploader.contentUploaderField;

		return (
			field.length > 0 &&
			field.closest(".reveal.new-content-reveal").hasClass("in-object-browser")
		);
	}
	/**
	 * Leaves the dialog once its last file is saved or removed, after anything was saved from it:
	 * the object browser's reveal closes, its field already holds every saved content; elsewhere
	 * the overview of all of them opens.
	 */
	finishDialog() {
		if (!this.savedContentIds.length) return;

		if (this.inObjectBrowser()) {
			this.savedContentIds = [];
			this.overviewPath = null;
			this.uploader.reveal.foundation("close");
		} else if (this.overviewPath) {
			$(window).off("beforeunload", this.uploader.eventHandlers.pageLeave);
			window.location.href = this.overviewPath;
		}
	}
	resetProgress(error) {
		this.saving = false;

		CalloutHelpers.show(error, "alert");
		this.updateProgressBar(0);
		this.uploader.updateCreateButton(error);
	}
	/**
	 * Saves the files that are ready. Leaving others out is confirmed first, so nobody leaves the
	 * dialog believing all of them were saved. Which files are ready is asked again on confirming:
	 * a validation answered while the confirmation was open counts.
	 */
	async start(event) {
		event.preventDefault();

		if (this.saving || this.confirmingSave) return;

		const files = this.uploader.files;
		const { ready } = uploadReadiness(files);
		if (!ready.length) return;

		if (ready.length === files.length) {
			this.submitFiles(ready);
			return;
		}

		this.confirmingSave = true;

		new ConfirmationModal({
			confirmationHeaderText: await I18n.translate(
				"frontend.upload.confirm_partial_save_header",
			),
			text: await I18n.translate("frontend.upload.confirm_partial_save_html", {
				count: files.length - ready.length,
				ready: ready.length,
				total: files.length,
			}),
			confirmationText: await I18n.translate("common.yes"),
			cancelText: await I18n.translate("common.no"),
			confirmationClass: "warning",
			cancelable: true,
			confirmationCallback: () => {
				this.confirmingSave = false;
				this.submitFiles(uploadReadiness(this.uploader.files).ready);
			},
			cancelCallback: () => {
				this.confirmingSave = false;
			},
		});
	}
	/**
	 * Sends +files+ to /things/bulk_create, numbered from 0 among themselves, with the contents
	 * saved from this dialog before, which the overview at the end lists as well. The
	 * BulkCreateChannel reports the outcome per file and once at the end.
	 *
	 * @param files [Array<AssetFile>] the files to save
	 */
	submitFiles(files) {
		if (this.saving || !files.length) return;

		const uploader = this.uploader;

		this.saving = true;
		DataCycle.disableElement(uploader.createButton);

		const formData = new FormData();
		if (uploader.globalFieldValues)
			for (const data of uploader.globalFieldValues)
				formData.append(data.name, data.value);

		formData.append("overlay_id", uploader.overlayId);
		for (const id of this.savedContentIds)
			formData.append("saved_content_ids[]", id);

		if (!formData.has("template") && uploader.templateName)
			formData.append("template", uploader.templateName);

		files[0]?.fileField
			?.get(0)
			?.scrollIntoView({ behavior: "smooth", block: "start" });

		files.forEach((file, i) => {
			file.fileField.addClass("creating");

			const attributeValues = cloneDeep(file.attributeFieldValues) || [];
			attributeValues.push({
				name: `thing[datahash][${uploader.assetKey}]`,
				value: file.assetId(),
			});
			attributeValues.push({
				name: "thing[uploader_field_id]",
				value: file.id,
			});
			for (const a of attributeValues) {
				a.name = `${a.name.slice(0, 5)}[${i}]${a.name.slice(5)}`;
			}

			if (attributeValues)
				for (const data of attributeValues)
					formData.append(data.name, data.value);
		});

		$(window).off("beforeunload", uploader.eventHandlers.pageLeave);

		uploader.createButtonIcon.attr("class", "fa fa-spinner fa-spin");

		DataCycle.httpRequest(
			"/things/bulk_create",
			{
				method: "POST",
				body: formData,
			},
			0,
		).catch((e) => this.submitFailed(e, files));
	}
	/**
	 * Releases a save that bulk_create refused, e.g. a 422 for an expired CSRF token: no
	 * BulkCreateChannel message will end it, and the dialog would stay locked. Any other failure
	 * -- a proxy timeout, a dropped connection -- may hide a save that is still running and
	 * reporting, so the dialog keeps waiting for its messages rather than allow sending the same
	 * files twice.
	 *
	 * @param error [Error] what DataCycle.httpRequest rejected with, its message the http status
	 * @param files [Array<AssetFile>] the files that were sent
	 */
	async submitFailed(error, files) {
		this.uploader.createButtonIcon.attr("class", "fa fa-exclamation-triangle");

		const status = Number(error.message);
		if (!(status >= 400 && status < 500)) return;

		for (const file of files) file.fileField.removeClass("creating");
		this.resetProgress(
			await I18n.translate("frontend.upload.error_saving_content"),
		);
	}
	/**
	 * Removes the saved files. It runs after a save in which every file sent was saved, so the files
	 * still in the dialog are the ones that save left out and keep their own state.
	 *
	 * @param ids [Array<String>] the uploader ids of the saved files
	 */
	saved(ids) {
		this.uploader.removeFiles(ids);

		this.saving = false;
		this.updateProgressBar(0);
		this.uploader.updateCreateButton();
	}
	updateProgressBar(progress) {
		const p = progress || 0;
		const button = this.uploader.createButton;

		button.find(".progress-value").text(p > 0 ? `${p}%` : "");
		button.find(".progress-bar > .progress-filled").css("width", `${p}%`);
	}
}

export default BulkSave;
