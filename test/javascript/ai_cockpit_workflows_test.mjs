// How the workflows tile reads a switch's answer and when it reloads (javascripts/ai_cockpit/workflows.js).
import assert from "node:assert/strict";
import { test } from "node:test";
import {
	answerOf,
	mayReload,
} from "../../app/assets/javascripts/ai_cockpit/workflows.js";

const json = (body) =>
	new Response(JSON.stringify(body), {
		headers: { "Content-Type": "application/json" },
	});

test("answerOf: switched on 200 alone, with the version a pause took offline", async () => {
	assert.deepEqual(await answerOf(json({ version_id: "v1" })), {
		versionId: "v1",
	});
	assert.deepEqual(await answerOf(json({ version_id: null })), {
		versionId: null,
	});
	for (const status of [204, 302, 401, 404, 502])
		assert.equal(
			await answerOf(new Response(null, { status })),
			null,
			String(status),
		);
});

test("mayReload only a visible, loaded tile while nothing switches, starts or has a menu open", () => {
	const idle = {
		visible: true,
		loaded: true,
		switching: false,
		starting: false,
		menuOpen: false,
	};

	assert.equal(mayReload(idle), true);
	assert.equal(mayReload({ ...idle, visible: false }), false);
	assert.equal(mayReload({ ...idle, loaded: false }), false);
	assert.equal(mayReload({ ...idle, switching: true }), false);
	assert.equal(mayReload({ ...idle, starting: true }), false);
	// a reload would morph the open "Neuer Workflow" menu shut under the pointer
	assert.equal(mayReload({ ...idle, menuOpen: true }), false);
});
