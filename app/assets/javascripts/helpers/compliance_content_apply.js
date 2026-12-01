import { sameField } from "./compliance_field_descriptor.js";

// The apply step of the content check: which reviewed fields go out, the request, and its answer.

// Fields that are editable here and whose reviewed final text differs from the saved value.
export function selectedEntries(entries) {
	return (entries || []).filter(
		(entry) =>
			entry.editable && entry.result?.editable && entry.review?.state.changed,
	);
}

// One PATCH for all of them, each with the digest of the value it was checked against, so the
// server skips a field saved since as stale. No automatic retry: a resend could only skip again.
export function applyEntries(url, { locale, check, entries }) {
	return DataCycle.httpRequest(
		url,
		{
			method: "PATCH",
			body: {
				locale,
				check,
				fields: entries.map((entry) => ({
					field: entry.result.field,
					saved_value_digest: entry.result.saved_value_digest,
					final_value: entry.review.state.finalValue,
				})),
			},
		},
		0,
	);
}

// The answer as a callout in the modal body, where the classificationPixie shows its own: success
// when every field went out, a warning naming each skipped field by its label with its reason.
export function outcomeCallout(response, entries, texts) {
	const { applied, skipped } = response;
	const callout = document.createElement("div");
	callout.className = `callout ${skipped.length ? "warning" : "success"}`;

	const summary = document.createElement("p");
	summary.textContent = counted(texts, "applied", applied.length);
	callout.append(summary);

	if (skipped.length) {
		const heading = document.createElement("p");
		heading.textContent = counted(texts, "skipped_count", skipped.length);
		const list = document.createElement("ul");
		list.className = "compliance-content-skipped";
		for (const { field, reason } of skipped) {
			const label = entries.find((entry) =>
				sameField(entry.result?.field || entry.field, field),
			)?.label;
			const item = document.createElement("li");
			item.textContent = `${label || field?.key}: ${texts[`skipped.${reason}`] || reason}`;
			list.append(item);
		}
		callout.append(heading, list);
	}

	if (applied.length) {
		const reload = document.createElement("p");
		reload.textContent = texts.reload_on_close;
		callout.append(reload);
	}
	return callout;
}

// +name+'s text for +count+, by I18n.countMapping: "<name>.one", ".other", and ".zero" for applied
function counted(texts, name, count) {
	return texts[`${name}.${I18n.countMapping(count)}`].replace(
		"%{count}",
		count,
	);
}
