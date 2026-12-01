// How the run buttons read the answers to a start and to the questions for its status
// (javascripts/ai_cockpit/workflow_runs.js).
import assert from "node:assert/strict";
import { test } from "node:test";
import {
	askAgain,
	endLink,
	ended,
	pollDelay,
	startOutcome,
} from "../../app/assets/javascripts/ai_cockpit/workflow_runs.js";

test("startOutcome: started on 202 alone, running on 409, failed otherwise", () => {
	assert.equal(startOutcome(202), "started");
	assert.equal(startOutcome(409), "running");
	for (const status of [0, 200, 204, 401, 404, 502])
		assert.equal(startOutcome(status), "failed", String(status));
});

test("pollDelay asks half a second after the start, then every 3 seconds for 2 minutes, every 15 seconds after", () => {
	assert.equal(pollDelay(0), 500);
	assert.equal(pollDelay(500), 3_000);
	assert.equal(pollDelay(119_999), 3_000);
	assert.equal(pollDelay(120_000), 15_000);
});

test("askAgain while the run is going or n8n or the network fails, not once the execution or the session is gone", () => {
	for (const status of [0, 502]) assert.equal(askAgain(status), true, String(status));
	for (const status of [401, 403, 404, 500])
		assert.equal(askAgain(status), false, String(status));
});

test("askAgain while the run runs, not once it has ended or waits, maybe for days", () => {
	for (const runStatus of ["running", "unknown"])
		assert.equal(askAgain(200, runStatus), true, runStatus);
	for (const runStatus of ["success", "error", "canceled", "waiting"])
		assert.equal(askAgain(200, runStatus), false, runStatus);
});

test("ended: a run ends successful, failed or canceled, not while it runs or n8n does not say", () => {
	for (const status of ["success", "error", "canceled"])
		assert.equal(ended(status), true, status);
	for (const status of ["running", "unknown", undefined])
		assert.equal(ended(status), false, String(status));
});

test("endLink offers the result a run left before its log, and nothing without either", () => {
	const log = "https://dc.example.com/n8n_session/new?return_to=%2Fn8n%2Fworkflow%2Fw1%2Fexecutions%2F42";
	const result = { result_url: "https://example.com/drafts/42", result_label: "Entwurf öffnen" };

	assert.deepEqual(endLink({ log_url: log, ...result }, "Protokoll"), {
		label: "Entwurf öffnen",
		href: "https://example.com/drafts/42",
	});
	assert.deepEqual(endLink({ log_url: log }, "Protokoll"), { label: "Protokoll", href: log });
	assert.equal(endLink({ log_url: null }, "Protokoll"), null);
});
