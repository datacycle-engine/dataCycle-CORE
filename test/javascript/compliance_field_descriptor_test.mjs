import assert from "node:assert/strict";
import { test } from "node:test";
import {
	complianceFieldDescriptor,
	sameField,
} from "../../app/assets/javascripts/helpers/compliance_field_descriptor.js";

const items = {
	"thing[datahash][additional_information][2][datahash]": {
		id: "22222222-2222-4222-8222-222222222222",
	},
	"thing[datahash][additional_information][3][datahash]": {
		template_name: "Ergänzende Information",
	},
	"thing[datahash][blocks][0][datahash]": { id: "11111111-1111-4111-8111-111111111111" },
	"thing[datahash][blocks][0][datahash][items][1][datahash]": {
		id: "33333333-3333-4333-8333-333333333333",
	},
};
const lookup = (prefix) => items[prefix];

test("a root field", () => {
	assert.deepEqual(complianceFieldDescriptor("thing[datahash][description]", lookup), {
		embedded_path: [],
		key: "description",
	});
});

test("a translated root field", () => {
	assert.deepEqual(
		complianceFieldDescriptor("thing[translations][de][description]", lookup),
		{ embedded_path: [], key: "description" },
	);
});

test("a saved block is identified by its id, not its position", () => {
	assert.deepEqual(
		complianceFieldDescriptor(
			"thing[datahash][additional_information][2][datahash][description]",
			lookup,
		),
		{
			embedded_path: [
				{ key: "additional_information", id: "22222222-2222-4222-8222-222222222222" },
			],
			key: "description",
		},
	);
});

test("a new block is identified by its template", () => {
	assert.deepEqual(
		complianceFieldDescriptor(
			"thing[datahash][additional_information][3][datahash][description]",
			lookup,
		).embedded_path,
		[{ key: "additional_information", template_name: "Ergänzende Information" }],
	);
});

test("nested blocks and a nested object leaf", () => {
	assert.deepEqual(
		complianceFieldDescriptor(
			"thing[datahash][blocks][0][datahash][items][1][datahash][address][description]",
			lookup,
		),
		{
			embedded_path: [
				{ key: "blocks", id: "11111111-1111-4111-8111-111111111111" },
				{ key: "items", id: "33333333-3333-4333-8333-333333333333" },
			],
			key: "address[description]",
		},
	);
});

test("an item without hidden identity inputs is not guessed", () => {
	assert.equal(
		complianceFieldDescriptor("thing[datahash][other][0][datahash][description]", lookup),
		null,
	);
});

test("sameField matches a key under the same saved blocks, in any property order", () => {
	const block = { key: "additional_information", id: "b1" };
	assert.equal(
		sameField(
			{ embedded_path: [block], key: "description" },
			{ key: "description", embedded_path: [{ id: "b1", key: "additional_information" }] },
		),
		true,
	);
	assert.equal(sameField({ key: "description" }, { key: "description", embedded_path: [] }), true);
	assert.equal(sameField({ embedded_path: [block], key: "name" }, { embedded_path: [block], key: "description" }), false);
	assert.equal(
		sameField({ embedded_path: [block], key: "description" }, { embedded_path: [{ ...block, id: "b2" }], key: "description" }),
		false,
	);
	const fresh = { key: "additional_information", template_name: "Ergänzende Information" };
	assert.equal(sameField({ embedded_path: [fresh], key: "description" }, { embedded_path: [fresh], key: "description" }), false);
});
