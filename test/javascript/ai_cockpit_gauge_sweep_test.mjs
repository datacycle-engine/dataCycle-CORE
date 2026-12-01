// How the Skala of "Auf einen Blick" sweeps up to its stop and back to its value, and which ticks it
// lights on the way (javascripts/ai_cockpit/gauge_sweep.js).
import assert from "node:assert/strict";
import { test } from "node:test";
import {
	SWEEP,
	raisedAt,
	sweepAt,
	ticksAt,
} from "../../app/assets/javascripts/ai_cockpit/gauge_sweep.js";

test("sweepAt starts at 0, reaches the stop after 460 ms and settles on the value after 900 ms more", () => {
	assert.deepEqual(SWEEP, { zones: 200, up: 460, down: 900 });
	assert.equal(sweepAt(0, 62), 0);
	assert.equal(sweepAt(SWEEP.up, 62), 100);
	assert.equal(sweepAt(SWEEP.up + SWEEP.down, 62), 62);
});

test("sweepAt speeds up on its way to the stop, turns without a halt and eases onto the value", () => {
	const rising = [0.25, 0.5, 0.75].map((t) => sweepAt(SWEEP.up * t, 62));
	const settling = [0.1, 0.25, 0.5].map((t) => sweepAt(SWEEP.up + SWEEP.down * t, 62));

	assert.deepEqual(rising, [6, 25, 56]);
	assert.ok(sweepAt(SWEEP.up + 20, 62) < 100);
	assert.deepEqual(settling, [...settling].sort((a, b) => b - a));
	assert.ok(settling.every((percent) => percent > 62 && percent < 100));
});

test("sweepAt counts on beyond the budget to the value", () => {
	assert.equal(sweepAt(SWEEP.up + SWEEP.down, 105), 105);
	assert.equal(sweepAt(SWEEP.up + SWEEP.down * 2, 105), 105);
});

test("ticksAt lights the ticks up to the number, from the track's gray to full color, as the server does", () => {
	const { lit, mix, angle } = ticksAt(62, 32);

	assert.equal(lit, 20);
	assert.equal(mix.length, 20);
	assert.equal(mix[0], 21);
	assert.equal(mix.at(-1), 100);
	assert.equal(angle.toFixed(2), "19.69");
	assert.deepEqual(ticksAt(0, 32), { lit: 0, mix: [], angle: null });
	assert.equal(ticksAt(140, 32).lit, 32);
});

test("raisedAt raises the ticks while they light up and lets them settle from the turn on, as the demo's fade", () => {
	assert.equal(raisedAt(5, 4, false, 32), true);
	assert.equal(raisedAt(31, 32, true, 32), false);
	// a step back short of the stop changes nothing, nor does standing still
	assert.equal(raisedAt(20, 21, true, 32), true);
	assert.equal(raisedAt(32, 32, true, 32), true);
});
