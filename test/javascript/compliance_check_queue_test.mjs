import assert from "node:assert/strict";
import { test } from "node:test";
import checkQueue from "../../app/assets/javascripts/helpers/compliance_check_queue.js";

// A worker whose answers the test releases by hand, in any order.
function controlledWorker() {
	const pending = new Map();
	let active = 0;
	let maxActive = 0;
	const worker = (item) =>
		new Promise((resolve, reject) => {
			active += 1;
			maxActive = Math.max(maxActive, active);
			pending.set(item, {
				resolve: (value) => {
					active -= 1;
					pending.delete(item);
					resolve(value);
				},
				reject: (error) => {
					active -= 1;
					pending.delete(item);
					reject(error);
				},
			});
		});
	return { worker, pending, max: () => maxActive };
}

const tick = () => new Promise((resolve) => setImmediate(resolve));

test("never more than two requests at once, and every field settles once", async () => {
	const { worker, pending, max } = controlledWorker();
	const settled = [];
	const queue = checkQueue(worker, {
		onSettled: (item, outcome) => settled.push([item, outcome.status]),
	});
	queue.add(["a", "b", "c", "d", "e"]);

	await tick();
	assert.deepEqual([...pending.keys()], ["a", "b"]);
	pending.get("b").resolve("ok");
	await tick();
	pending.get("a").reject(new Error("503"));
	await tick();
	for (const item of ["c", "d", "e"]) {
		pending.get(item).resolve("ok");
		await tick();
	}

	assert.equal(max(), 2);
	assert.deepEqual(settled, [
		["b", "fulfilled"],
		["a", "rejected"],
		["c", "fulfilled"],
		["d", "fulfilled"],
		["e", "fulfilled"],
	]);
});

test("a retry added while two checks run waits for a free lane", async () => {
	const { worker, pending, max } = controlledWorker();
	const settled = [];
	const queue = checkQueue(worker, {
		onSettled: (item, outcome) => settled.push([item, outcome.status]),
	});
	queue.add(["a", "b", "c"]);

	await tick();
	pending.get("a").reject(new Error("502"));
	await tick();
	assert.deepEqual([...pending.keys()], ["b", "c"]);

	queue.add(["a"]);
	await tick();
	assert.deepEqual([...pending.keys()], ["b", "c"]);

	pending.get("b").resolve("ok");
	await tick();
	assert.deepEqual([...pending.keys()], ["c", "a"]);
	pending.get("a").resolve("ok");
	pending.get("c").resolve("ok");
	await tick();

	assert.equal(max(), 2);
	assert.deepEqual(settled, [
		["a", "rejected"],
		["b", "fulfilled"],
		["a", "fulfilled"],
		["c", "fulfilled"],
	]);
});

test("closing stops scheduling and drops late answers", async () => {
	const { worker, pending } = controlledWorker();
	const settled = [];
	let closed = false;
	const queue = checkQueue(worker, {
		isCancelled: () => closed,
		onSettled: (item) => settled.push(item),
	});
	queue.add(["a", "b", "c"]);

	await tick();
	closed = true;
	pending.get("a").resolve("late");
	pending.get("b").resolve("late");
	await tick();

	assert.deepEqual(settled, []);
	assert.equal(pending.has("c"), false);
});

test("no fields, no requests", async () => {
	let calls = 0;
	checkQueue(() => calls++).add([]);
	await tick();
	assert.equal(calls, 0);
});
