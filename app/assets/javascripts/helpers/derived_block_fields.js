import set from "lodash/set.js";

// The form fields of a block a pixie derives from another (the targetingPixie's teaser, #47876):
// AiLectorImprovementButton#insertAsNewBlock names them, EmbeddedCopyActions#copySource writes them
// into the copy it renders.

// The new text in the improved field and each configured value in its sibling field, e.g.
// derivedBlockFields("thing[datahash][a][0][translations][de][description]", "Kurz.", { name: "Teaser" })
// -> { "…[translations][de][description]": "Kurz.", "…[translations][de][name]": "Teaser" }.
export function derivedBlockFields(key, text, newBlock = {}) {
	const fields = { [key]: text };
	for (const [attribute, value] of Object.entries(newBlock ?? {}))
		fields[key.replace(/\[[^[\]]+\]$/, `[${attribute}]`)] = value;

	return fields;
}

// Writes the +fields+ inside the item named +prefix+ into its +copyData+, at their path below that
// prefix; a field of another item is left out.
export function applyFields(copyData, prefix, fields = {}) {
	for (const [name, value] of Object.entries(fields))
		if (name.startsWith(prefix))
			set(copyData, name.slice(prefix.length), value);

	return copyData;
}
