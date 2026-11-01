// The asset uploader saves the files that are complete and keeps the others in the dialog (#52687).
// Which file is which is decided here, from the state an AssetFile carries.
import assert from "node:assert/strict";
import { test } from "node:test";
import {
	missingMetadataLabels,
	uploadReadiness,
} from "../../app/assets/javascripts/helpers/upload_readiness.js";

const file = (state = {}) => ({
	uploaded: true,
	uploading: false,
	validating: false,
	attributeFieldsValidated: true,
	errors: undefined,
	...state,
});

test("an uploaded file whose metadata validated is ready", () => {
	const ready = file();

	assert.deepEqual(uploadReadiness([ready]).ready, [ready]);
});

test("an uploaded file whose metadata did not validate is incomplete", () => {
	const incomplete = file({ attributeFieldsValidated: false });

	assert.deepEqual(uploadReadiness([incomplete]), {
		ready: [],
		pending: [],
		incomplete: [incomplete],
		failed: [],
	});
});

test("a file still uploading, queued or being validated is pending", () => {
	const uploading = file({ uploaded: false, uploading: true });
	const queued = file({ uploaded: false, attributeFieldsValidated: false });
	const validating = file({ validating: true });

	assert.deepEqual(uploadReadiness([uploading, queued, validating]).pending, [
		uploading,
		queued,
		validating,
	]);
});

test("a file with an upload or duplicate error has failed, whatever else it carries", () => {
	const uploadError = file({ uploaded: false, errors: "Uploadfehler" });
	const duplicate = file({ uploaded: false, errors: "Duplikate gefunden!" });

	assert.deepEqual(uploadReadiness([uploadError, duplicate]), {
		ready: [],
		pending: [],
		incomplete: [],
		failed: [uploadError, duplicate],
	});
});

test("the groups keep the order of the files", () => {
	const files = [file(), file({ attributeFieldsValidated: false }), file()];

	assert.deepEqual(uploadReadiness(files).ready, [files[0], files[2]]);
});

const attributeValues = {
	author: { label: "Fotograf" },
	copyright_holder: { label: "Rechteinhaber" },
	content_location: { label: "Aufnahmeort" },
};

test("the missing metadata is named by the labels of the upload mask", () => {
	assert.deepEqual(
		missingMetadataLabels(
			{ copyright_holder: ["ist ein Pflichtfeld"], author: ["ist ein Pflichtfeld"] },
			attributeValues,
		),
		["Rechteinhaber", "Fotograf"],
	);
});

test("an attribute without a label in the tile is named by its key", () => {
	assert.deepEqual(
		missingMetadataLabels(
			{ caption: ["ist ein Pflichtfeld"], author: ["ist ein Pflichtfeld"] },
			attributeValues,
		),
		["caption", "Fotograf"],
	);
});

test("no errors name nothing", () => {
	assert.deepEqual(missingMetadataLabels(undefined, attributeValues), []);
});
