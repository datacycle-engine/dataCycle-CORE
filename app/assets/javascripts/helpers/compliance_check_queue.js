// Runs one check per field with at most +concurrency+ requests in flight, so a content with
// twenty text blocks neither waits for them one by one nor fires twenty model calls at once.
//
// One queue serves a whole modal session: add() takes the first fields and every retried one, and
// a retry waits for a free lane like any other field. +worker(item)+ returns a promise; every item
// added settles exactly once, as fulfilled or rejected, and +onSettled(item, outcome)+ is told about
// it. Once +isCancelled()+ answers true (the modal closed), nothing new starts and late answers of
// running requests are not reported.
export default function checkQueue(
	worker,
	{ concurrency = 2, isCancelled = () => false, onSettled = () => {} } = {},
) {
	const waiting = [];
	let running = 0;

	const next = () => {
		while (running < concurrency && waiting.length && !isCancelled()) {
			const item = waiting.shift();
			running += 1;
			Promise.resolve()
				.then(() => worker(item))
				.then(
					(value) => ({ status: "fulfilled", value }),
					(reason) => ({ status: "rejected", reason }),
				)
				.then((outcome) => {
					running -= 1;
					try {
						if (!isCancelled()) onSettled(item, outcome);
					} finally {
						next();
					}
				});
		}
	};

	return {
		add(items) {
			waiting.push(...items);
			next();
		},
	};
}
