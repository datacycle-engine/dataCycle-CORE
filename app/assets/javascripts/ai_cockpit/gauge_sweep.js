/**
 * "Auf einen Blick" tests its gauge, the demo's Skala, once as it comes into view and its tile has
 * risen into place: the zones of the budget fade in, then the ticks light up to the stop and fall back
 * to the value while the number counts along, and from the turn on all ticks but the current one
 * settle into dots. The server draws the settled gauge (ai_cockpit/_glance.html.erb), which reduced
 * motion keeps: the layout then leaves .ac-sweep off.
 *
 * The workflows tile brings "Auf einen Blick" along and replaces it, so each frame of the sweep paints
 * whichever gauge the tile holds by then, and a gauge arriving after the sweep stays settled. Every
 * gauge gets the gradient its lit ticks show when a pointer raises them (_gauge.scss, --m).
 */

/** The sweep in ms, as the demo's of 16.11.2026: the zones fading in, up to the stop, back to the value. */
export const SWEEP = { zones: 200, up: 460, down: 900 };

const easeIn = (t) => t * t;
const easeOut = (t) => 1 - (1 - t) ** 4;

/**
 * The number accelerates up to the stop and turns there without a halt, then eases onto the value.
 *
 * @param {number} elapsed ms since the sweep began
 * @param {number} percent the value, e.g. 62, or 105 beyond the budget
 * @returns {number} the number the gauge shows at that moment
 */
export function sweepAt(elapsed, percent) {
	if (elapsed < SWEEP.up)
		return Math.round(easeIn(Math.max(elapsed, 0) / SWEEP.up) * 100);

	const settled = easeOut(Math.min((elapsed - SWEEP.up) / SWEEP.down, 1));
	return Math.round(100 + (percent - 100) * settled);
}

/**
 * The ticks a number lights, as AiCockpitHelper#ai_cockpit_gauge_ticks counts them, the lit ones from
 * the track's gray (18 %) to their full color at the current one, as the demo's paint().
 *
 * @param {number} percent the number the gauge shows
 * @param {number} count all ticks, AiCockpitHelper::GAUGE_TICKS
 * @returns {{ lit: number, mix: number[], angle: number|null }} how many ticks are lit, each lit
 *   one's share of its color in %, and the pointer's turn in degrees, null while none is lit
 */
export function ticksAt(percent, count) {
	const lit = Math.round((Math.min(Math.max(percent, 0), 100) / 100) * count);
	return {
		lit,
		mix: Array.from({ length: lit }, (_, index) =>
			Math.round(18 + 82 * ((index + 1) / lit) ** 1.15),
		),
		angle: lit > 0 ? ((lit - 0.5) / count - 0.5) * 180 : null,
	};
}

/**
 * The ticks stand raised while they light up, and settle into dots from the turn on, once the lit ones
 * fall back from close to the stop, as the demo's fade.
 *
 * @param {number} lit the ticks lit now
 * @param {number} last the ticks lit a frame before
 * @param {boolean} raised whether they stood raised a frame before
 * @param {number} count all ticks
 * @returns {boolean} whether they stand raised now
 */
export function raisedAt(lit, last, raised, count) {
	if (lit > last) return true;
	if (lit < last && last >= count * 0.9) return false;
	return raised;
}

/**
 * @param {HTMLElement} gauge
 * @param {number} percent
 * @returns {number} the ticks lit
 */
function paint(gauge, percent) {
	const ticks = gauge.querySelectorAll(".ac-gauge__tick");
	const { lit, mix, angle } = ticksAt(percent, ticks.length);
	ticks.forEach((tick, index) => {
		tick.classList.toggle("ac-gauge__tick--on", index < lit);
		tick.classList.toggle("ac-gauge__tick--current", index === lit - 1);
		if (index < lit) tick.style.setProperty("--m", `${mix[index]}%`);
	});

	const pointer = gauge.querySelector(".ac-gauge__pointer");
	if (angle === null) pointer?.removeAttribute("transform");
	else
		pointer?.setAttribute("transform", `rotate(${angle.toFixed(2)} 100 100)`);
	return lit;
}

/**
 * @param {HTMLElement | null} tiles the tiles' container, which holds "Auf einen Blick"
 */
export default function initGaugeSweep(tiles) {
	if (!tiles) return;

	let state = document.documentElement.classList.contains("ac-sweep")
		? "waiting"
		: "done";
	let observer;
	// what the sequence did so far, for a gauge the workflows tile brings in midway (carry)
	let zoned = false;
	let raised = false;
	let number = 0;
	const current = () => tiles.querySelector(".ac-gauge[data-ai-cockpit-gauge]");

	// a gauge waiting for its sweep says 0, as the demo's does
	const prime = (gauge) => {
		const value = gauge.querySelector(".ac-gauge__value");
		gauge.dataset.value ??= value.textContent;
		value.textContent = gauge.dataset.value.replace(/\d+/, 0);
		gauge.classList.add("ac-gauge--primed");
	};

	const finish = (gauge) => {
		if ("sweepDone" in gauge.dataset) return;

		gauge.dataset.sweepDone = "";
		if (gauge.dataset.value)
			gauge.querySelector(".ac-gauge__value").textContent = gauge.dataset.value;
		paint(gauge, Number(gauge.dataset.aiCockpitGauge));
		gauge.classList.remove("ac-gauge--raised", "ac-gauge--sweeping");
		gauge.classList.add("ac-gauge--swept");
	};

	// A gauge the workflows tile brings in while the zones fade in or the sweep runs takes the state
	// of the one it replaced, before the browser paints it: the observer's callback runs first.
	const carry = (gauge) => {
		prime(gauge);
		gauge.classList.toggle("ac-gauge--zoned", zoned);
		if (state !== "sweeping") return;

		gauge.querySelector(".ac-gauge__value").textContent =
			gauge.dataset.value.replace(/\d+/, number);
		paint(gauge, number);
		gauge.classList.add("ac-gauge--sweeping");
		gauge.classList.toggle("ac-gauge--raised", raised);
	};

	const run = () => {
		state = "sweeping";
		const start = performance.now();
		let last = -1;
		const step = (now) => {
			const gauge = current();
			if (!gauge) {
				state = "done";
				return;
			}

			const elapsed = now - start;
			if (elapsed >= SWEEP.up + SWEEP.down) {
				state = "done";
				finish(gauge);
				return;
			}

			const value = gauge.querySelector(".ac-gauge__value");
			gauge.dataset.value ??= value.textContent;
			number = sweepAt(elapsed, Number(gauge.dataset.aiCockpitGauge));
			value.textContent = gauge.dataset.value.replace(/\d+/, number);
			const lit = paint(gauge, number);
			raised = raisedAt(
				lit,
				last,
				raised,
				gauge.querySelectorAll(".ac-gauge__tick").length,
			);
			gauge.classList.toggle("ac-gauge--raised", raised);
			gauge.classList.add("ac-gauge--zoned", "ac-gauge--sweeping");
			last = lit;
			requestAnimationFrame(step);
		};
		requestAnimationFrame(step);
	};

	// the zones fade in once the tile has risen into place (_rise.scss), and the sweep follows them
	const begin = async () => {
		for (;;) {
			const tile = current()?.closest(".ac-glance-tile");
			const rising = (tile?.getAnimations?.() ?? []).filter(
				(animation) => animation.playState === "running",
			);
			if (rising.length === 0) break;
			await Promise.all(
				rising.map((animation) => animation.finished.catch(() => {})),
			);
		}
		zoned = true;
		current()?.classList.add("ac-gauge--zoned");
		setTimeout(run, SWEEP.zones);
	};

	const watch = () => {
		const gauge = current();
		if (!gauge) return;
		if (state === "done") {
			finish(gauge);
			return;
		}
		if (state === "beginning" || state === "sweeping") {
			carry(gauge);
			return;
		}

		prime(gauge);
		observer?.disconnect();
		observer = new IntersectionObserver(
			([entry]) => {
				if (!entry.isIntersecting) return;
				observer.disconnect();
				state = "beginning";
				begin();
			},
			{ threshold: 0.6 },
		);
		observer.observe(gauge);
	};

	watch();
	new MutationObserver(watch).observe(tiles, { childList: true });
}
