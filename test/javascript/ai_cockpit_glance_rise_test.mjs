// How the workflows tile's answer waits to replace "Auf einen Blick" while it rises with the page
// (javascripts/ai_cockpit/glance_rise.js).
import assert from "node:assert/strict";
import { test } from "node:test";
import { deferGlance } from "../../app/assets/javascripts/ai_cockpit/glance_rise.js";

const streamEvent = (target, rendered) => ({
	target: { getAttribute: (name) => (name === "target" ? target : null) },
	detail: { render: (stream) => rendered.push(stream) },
});

test("deferGlance renders the replacement of the glance once the rise is over", async () => {
	const rendered = [];
	let rise;
	const risen = new Promise((resolve) => {
		rise = resolve;
	});
	const event = streamEvent("ac-glance", rendered);

	deferGlance(event, risen);
	const rendering = event.detail.render("stream");
	await Promise.resolve();

	assert.deepEqual(rendered, []);
	rise();
	await rendering;
	assert.deepEqual(rendered, ["stream"]);
});

test("deferGlance leaves every other stream to render at once", () => {
	const rendered = [];
	const event = streamEvent("ac-greeting-lead", rendered);

	deferGlance(event, new Promise(() => {}));
	event.detail.render("stream");

	assert.deepEqual(rendered, ["stream"]);
});
