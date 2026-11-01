import DomElementHelpers from "../helpers/dom_element_helpers";
import { uploadReadiness } from "../helpers/upload_readiness";
import AssetFile from "./asset_uploader/asset_file";
import BulkSave from "./asset_uploader/bulk_save";

class AssetUploader {
	constructor(reveal) {
		this.reveal = $(reveal);
		this.validation = this.reveal.data("validation");
		this.type = this.reveal.data("type");
		this.templateName = this.reveal.data("template");
		this.remoteOptions = this.reveal.data("remote-options") || {};
		this.contentUploader = this.reveal.data("content-uploader");
		this.contentUploaderField = $(
			`.content-uploader[data-asset-uploader="${this.reveal.attr("id")}"]`,
		);
		this.fileField = this.reveal.find('input[type="file"].upload-file');
		this.uploadForm = this.reveal.find(".content-upload-form");
		this.createButton = this.uploadForm.find(".content-create-button");
		this.createButtonIcon = this.createButton.find(".button-text .fa");
		this.assetReloadButton = this.uploadForm.find(".asset-reload-button");
		this.renderedAttributes = this.reveal.data("rendered-attributes") || {};
		this.formAttributes = this.reveal.data("form-attributes") || {};
		this.showNewForm = Object.keys(this.formAttributes).length > 0;
		this.createDuplicates = this.reveal.data("create-duplicates");
		this.locale = this.reveal.data("locale") || "de";
		this.overlayId = this.reveal.attr("id");
		this.assetKey = this.reveal.data("asset-key") || "asset";
		this.globalFieldValues = [];
		this.ajaxRequests = [];
		this.autocompleteRequests = {};
		this.files = [];
		this.createAssetsRequest;
		this.eventHandlers = {
			pageLeave: this.pageLeaveHandler.bind(this),
		};
		this.renderQueue = [];
		this.bulkSave = new BulkSave(this);
		this.init();
	}
	init() {
		this.reveal.addClass("dc-asset-uploader");
		this.reveal.on("open.zf.reveal", this.openReveal.bind(this));
		this.reveal.on("closed.zf.reveal", this.closeReveal.bind(this));
		this.reveal.on("dc:upload:setFiles", (_e, data) =>
			this.validateFiles(data.fileList),
		);
		this.reveal.on("dc:upload:setIds", this.importAssetIds.bind(this));
		this.reveal.on(
			"click",
			".file-for-upload .cancel-upload-button",
			this.removeFileHandler.bind(this),
		);

		if (this.contentUploader)
			this.createButton.on("click", (event) => this.bulkSave.start(event));

		this.bulkSave.subscribe();
	}
	pageLeaveHandler(e) {
		e.preventDefault();
		e.returnValue = "";
		return e.returnValue;
	}
	removeFileHandler(event) {
		event.preventDefault();
		event.stopPropagation();

		const target = $(event.currentTarget).closest(".file-for-upload").remove();

		this.files = this.files.filter((f) => f.id !== target.data("id"));
		this.updateCreateButton();

		if (!this.files.length && !this.bulkSave.saving)
			this.bulkSave.finishDialog();
	}
	importAssetIds(event, data) {
		event.preventDefault();
		event.stopPropagation();

		this.reveal.foundation("open");

		const parsedAssets = this.parseAssetsForImport(data.assets);

		if (parsedAssets.length) {
			for (const f of parsedAssets) {
				this.checkFileAndQueue(f.file, f);
			}
		}
	}
	parseAssetsForImport(assets) {
		if (!assets?.length) return [];

		return assets.map((a) => {
			let duplicateCandidates = a.duplicate_candidates;

			if (duplicateCandidates?.length)
				duplicateCandidates = duplicateCandidates.map((d) => {
					return {
						id: d.id,
						thumbnail_url: d.metadata?.thumbnail_url,
					};
				});

			return {
				uploaded: true,
				file: {
					type: a.content_type,
					name: a.name,
					size: a.file_size,
				},
				fileUrl: a.file.url,
				asset: a,
				dataImported: {
					duplicateCandidates: duplicateCandidates,
					warning: a.warning,
				},
			};
		});
	}
	openReveal(_event) {
		$(window).on("beforeunload", this.eventHandlers.pageLeave);
		this.reveal.parent(".reveal-overlay").addClass("content-reveal-overlay");
	}
	closeReveal(_event) {
		$(window).off("beforeunload", this.eventHandlers.pageLeave);
		this.contentUploaderField.trigger("dc:upload:filesChanged");
		$(".asset-selector-reveal:visible").trigger("open.zf.reveal");
	}
	fileByFieldId(id) {
		return this.files.find((f) => f.id === id);
	}
	removeFiles(fieldIds) {
		let idArray = fieldIds;
		if (!Array.isArray(idArray)) idArray = [idArray];
		if (idArray.length === 0) return;

		for (const f of this.files.filter((f) => idArray.includes(f.id))) {
			DomElementHelpers.slideUp(f.fileField.get(0)).then(() => {
				f.fileField.remove();
			});
		}

		this.files = this.files.filter((f) => !idArray.includes(f.id));
	}
	enableButtons() {
		this.uploadForm.find(".upload-file").attr("disabled", false);
		this.ajaxRequests = [];
	}
	checkRequests() {
		$.when.apply(undefined, this.ajaxRequests).then(
			() => this.enableButtons(),
			() => this.enableButtons(),
		);
	}
	validateFiles(fileList = undefined) {
		if (this.bulkSave.saving) return;
		if (!fileList?.length) return;

		for (const file of fileList) {
			this.checkFileAndQueue(file);
		}
	}
	async checkFileAndQueue(file, fileOptions = {}) {
		if (this.files.find((f) => f.file.name === file.name)) return;

		this.addToRenderQueue(
			new AssetFile(this, Object.assign({ file: file }, fileOptions)),
		);

		this.updateCreateButton(
			await I18n.translate("frontend.upload.metadata_warning.many"),
		);
	}
	addToRenderQueue(file) {
		if (!this.renderQueue.length)
			requestAnimationFrame(this.renderFiles.bind(this));

		this.renderQueue.push(file);
	}
	async renderFiles() {
		try {
			for (const file of this.renderQueue) {
				await file.renderFile();
				this.files.push(file);
				this.startNextFileUpload();
			}
		} finally {
			this.renderQueue.length = 0;
			this.updateCreateButton();
		}
	}
	startNextFileUpload() {
		if (this.files.filter((f) => f.uploading).length >= 20) return;

		const nextFile = this.files.find(
			(f) => !f.uploading && !f.uploaded && !f.errors,
		);

		if (!nextFile) return;

		nextFile._uploadFile();
	}
	/**
	 * Enables the save button once a file is ready and none is still on its way: a file being
	 * rendered, uploaded or validated would otherwise be left out just before it is ready. Files
	 * with incomplete metadata do not hold it back (#52687); the tooltip counts them.
	 *
	 * @param error [String, null] shown in the tooltip instead, e.g. why a save failed
	 */
	async updateCreateButton(error = null) {
		if (this.bulkSave.saving) return;

		const { ready, pending, incomplete } = uploadReadiness(this.files);
		const saveable =
			ready.length > 0 && !pending.length && !this.renderQueue.length;
		let e = error;

		this.createButtonIcon.attr(
			"class",
			saveable && ready.length === this.files.length
				? "fa fa-check"
				: "fa fa-exclamation-triangle",
		);

		if (saveable) DataCycle.enableElement(this.createButton);
		else DataCycle.disableElement(this.createButton);

		if (!e && (pending.length || this.renderQueue.length))
			e = await I18n.translate("frontend.upload.running");
		else if (!e && incomplete.length)
			e = await I18n.translate("frontend.upload.incomplete_files", {
				count: incomplete.length,
				total: this.files.length,
			});
		else if (!e && !saveable)
			e = await I18n.translate("frontend.upload.missing_metadata");

		if (e)
			this.createButton.attr(
				"data-dc-tooltip",
				`${await I18n.translate("frontend.upload.error")}: ${e}`,
			);
		else this.createButton.removeAttr("data-dc-tooltip");
	}
}

export default AssetUploader;
