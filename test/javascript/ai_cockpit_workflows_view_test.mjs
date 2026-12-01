// Tiles or a list for the workflows, and the order their cards keep while the page lives
// (javascripts/ai_cockpit/workflows_view.js and workflows.js).
import assert from "node:assert/strict";
import { test } from "node:test";
import { keepOrder } from "../../app/assets/javascripts/ai_cockpit/workflows.js";
import { viewOf } from "../../app/assets/javascripts/ai_cockpit/workflows_view.js";

test("viewOf takes a list or tiles, and tiles for anything else", () => {
	assert.deepEqual(
		["list", "tiles", "grid", null, undefined].map(viewOf),
		["list", "tiles", "tiles", "tiles", "tiles"],
	);
});

test("keepOrder takes the server's first order and keeps it while the cards stay the same", () => {
	const first = keepOrder(undefined, ["failed", "active", "manual"]);

	assert.deepEqual(first, ["failed", "active", "manual"]);
	// switched off, "active" would move to the end
	assert.deepEqual(keepOrder(first, ["failed", "manual", "active"]), first);
});

test("keepOrder drops a card that left, and a new card brings the server's order along", () => {
	const kept = ["failed", "active", "manual"];

	assert.deepEqual(keepOrder(kept, ["manual", "failed"]), ["failed", "manual"]);
	assert.deepEqual(keepOrder(kept, ["new", "manual", "failed", "active"]), [
		"new",
		"manual",
		"failed",
		"active",
	]);
});
