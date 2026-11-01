/**
 * Sorts the files of an asset uploader by whether they can be saved now. The uploader saves the
 * ready files and keeps the others in its dialog (#52687).
 *
 * - failed: an upload or duplicate error (+file.errors+), shown in its own tile and never sent
 * - pending: queued, uploading, or its metadata still being validated
 * - ready: uploaded and its metadata validated
 * - incomplete: uploaded, but its metadata did not validate
 *
 * @param files [Array<AssetFile>] the uploader's files
 * @return [Object] {ready, pending, incomplete, failed}, each in the order of +files+
 */
export function uploadReadiness(files) {
	const groups = { ready: [], pending: [], incomplete: [], failed: [] };

	for (const file of files) groups[uploadState(file)].push(file);

	return groups;
}

function uploadState(file) {
	if (file.errors) return "failed";
	if (!file.uploaded || file.uploading || file.validating) return "pending";

	return file.attributeFieldsValidated ? "ready" : "incomplete";
}

/**
 * Names the attributes /things/validate found fault with, by their label in the uploader's tile,
 * or by their key where the tile shows no such attribute.
 *
 * @param validationErrors [Object] the validation errors, keyed by attribute
 * @param attributeValues [Object] the tile's attributes, keyed by attribute, each with a label
 * @return [Array<String>] the names, in the order of +validationErrors+
 */
export function missingMetadataLabels(validationErrors, attributeValues) {
	return Object.keys(validationErrors || {}).map(
		(key) => attributeValues?.[key]?.label || key,
	);
}
