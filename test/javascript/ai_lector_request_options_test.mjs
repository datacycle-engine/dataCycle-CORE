// What the improvement dialog sends with each step (#47876): a refinement ("Verfeinern") used to
// lose the keywords and requirements of the context step.
import assert from "node:assert/strict";
import { test } from "node:test";
import { improvementRequestOptions } from "../../app/assets/javascripts/helpers/ai_lector_request_options.js";

const values = {
	userContext: "Familienwanderung; Du-Form",
	feedback: "kürzer",
	previousResponse: "<p>Erste Fassung.</p>",
};

test("the context step sends its keywords", () => {
	assert.deepEqual(improvementRequestOptions("context", values), {
		user_context: "Familienwanderung; Du-Form",
	});
});

test("a refinement sends the keywords of the context step along with the feedback", () => {
	assert.deepEqual(improvementRequestOptions("finetuning", values), {
		user_context: "Familienwanderung; Du-Form",
		feedback: "kürzer",
		previous_response: "<p>Erste Fassung.</p>",
	});
});

test("an improvement without a context step sends nothing besides the text", () => {
	assert.deepEqual(improvementRequestOptions("idle", values), {});
});
