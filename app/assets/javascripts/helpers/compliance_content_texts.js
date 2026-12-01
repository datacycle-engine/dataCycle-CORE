const T = "feature.compliance_pixie.content";
const SKIP_REASONS = ["stale", "not_editable", "not_eligible", "unchanged"];
// The outcome of an apply, by I18n.countMapping (outcomeCallout).
const COUNTS = [
	"applied.zero",
	"applied.one",
	"applied.other",
	"skipped_count.one",
	"skipped_count.other",
];
// The field states markField shows. A findings state always counts at least one finding, so
// I18n.countMapping picks "one" or "other".
const STATES = [
	"pending",
	"active",
	"failed",
	"empty",
	"clean",
	"findings.one",
	"findings.other",
];

// Every text the content check shows, loaded once per modal opening and keyed by the name its
// users look up: "progress", "skipped.stale", "state.findings.other", ...
export default async function complianceContentTexts() {
	const keys = {
		progress: `${T}.progress`,
		apply: `${T}.apply`,
		retry: `${T}.retry`,
		failed: `${T}.failed`,
		reload_on_close: `${T}.reload_on_close`,
		pending: `${T}.pending`,
		no_fields: "feature.compliance_pixie.no_fields",
		close: "actions.close_overlay",
		...Object.fromEntries(
			SKIP_REASONS.map((reason) => [
				`skipped.${reason}`,
				`${T}.skipped_reasons.${reason}`,
			]),
		),
		...Object.fromEntries(COUNTS.map((count) => [count, `${T}.${count}`])),
		...Object.fromEntries(
			STATES.map((state) => [`state.${state}`, `${T}.states.${state}`]),
		),
	};
	const values = await Promise.all(
		Object.values(keys).map((key) => I18n.t(key)),
	);
	return Object.fromEntries(
		Object.keys(keys).map((name, index) => [name, values[index]]),
	);
}
