// A pixie that is not cached (descriptionPixie, stockPixie) is billed for every request that reaches
// its model, so DataCycle.httpRequest must not send it again after a 5xx (#47882); a cached one's
// answer is the annotation service's, cached there as well, and keeps the client's retries.
import assert from "node:assert/strict";
import { test } from "node:test";
import PixieHelpers from "../../app/assets/javascripts/helpers/pixie_helpers.js";

const requests = [];
globalThis.DataCycle = {
	httpRequest: (url, options, retries) => {
		requests.push({ url, retries });

		return Promise.resolve({ text: "Ein Aussichtspunkt." });
	},
};

const run = (url, cached) =>
	PixieHelpers.run({
		request: [url, { attribute_key: "description" }],
		cached,
		extract: (payload) => [payload.text],
		apply: () => {},
		report: () => {},
		hold: () => () => {},
		emptyKey: "frontend.description_pixie.no_suggestion",
		failedKey: "frontend.description_pixie.failed",
	});

test("a pixie that is not cached is sent once", async () => {
	await run("/things/1/generate_description", false);

	assert.equal(requests.at(-1).retries, 0);
});

test("a cached pixie keeps the client's retries", async () => {
	await run("/things/1/generate_image_annotation", true);

	assert.equal(requests.at(-1).retries, undefined);
});
