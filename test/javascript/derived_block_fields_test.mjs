// The fields of the block the targetingPixie's teaser goes into (#47876): the button names them
// (AiLectorImprovementButton#insertAsNewBlock), the list writes them into the copy it renders
// (EmbeddedCopyActions#copySource).
import assert from "node:assert/strict";
import { test } from "node:test";
import {
	applyFields,
	derivedBlockFields,
} from "../../app/assets/javascripts/helpers/derived_block_fields.js";

const item = "thing[datahash][additional_information][0]";

test("a translated field's sibling is named in the same locale", () => {
	assert.deepEqual(
		derivedBlockFields(`${item}[translations][de][description]`, "Kurz.", {
			name: "Teaser",
		}),
		{
			[`${item}[translations][de][description]`]: "Kurz.",
			[`${item}[translations][de][name]`]: "Teaser",
		},
	);
});

test("an untranslated field's sibling is named in the datahash", () => {
	assert.deepEqual(
		derivedBlockFields(`${item}[datahash][description]`, "Kurz.", {
			name: "Teaser",
		}),
		{
			[`${item}[datahash][description]`]: "Kurz.",
			[`${item}[datahash][name]`]: "Teaser",
		},
	);
});

test("without configured values only the improved field is replaced", () => {
	assert.deepEqual(
		derivedBlockFields(`${item}[datahash][description]`, "Kurz.", null),
		{ [`${item}[datahash][description]`]: "Kurz." },
	);
});

test("the copy's data takes the fields of its own item and no other", () => {
	const copyData = {
		datahash: { template_name: "Ergänzende Information" },
		translations: { de: { name: "Beschreibung", description: "<p>Lang.</p>" } },
	};

	applyFields(copyData, item, {
		...derivedBlockFields(`${item}[translations][de][description]`, "Kurz.", {
			name: "Teaser",
		}),
		"thing[datahash][additional_information][1][translations][de][name]":
			"Fremd",
	});

	assert.deepEqual(copyData, {
		datahash: { template_name: "Ergänzende Information" },
		translations: { de: { name: "Teaser", description: "Kurz." } },
	});
});
