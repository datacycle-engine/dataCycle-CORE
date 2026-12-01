// One field's row in the content check's list: a button that opens its review, the visible
// state (still dots while queued, moving dots while checked, the finding count) and a retry once
// it failed.
//
// The visible state is decoration (aria-hidden); the same state is spoken as part of the
// button's name, e.g. "Beschreibung, 2 Hinweise", so a screen reader hears it on focus.

// Appends the row to +list+ and returns the field's entry; +onOpen(entry)+ runs on click.
export function fieldEntry(field, list, onOpen) {
	const item = document.createElement("li");
	const button = document.createElement("button");
	button.type = "button";
	button.className = "compliance-content-field";
	button.textContent = field.label;
	const stateText = document.createElement("span");
	stateText.className = "show-for-sr";
	button.append(stateText);
	const status = document.createElement("span");
	status.className = "compliance-content-status";
	status.setAttribute("aria-hidden", "true");
	item.append(button, status);
	list.append(item);

	const entry = { ...field, item, button, stateText, status };
	button.addEventListener("click", () => onOpen(entry));
	return entry;
}

// Shows +state+ (pending, active, failed, or a result state: empty, clean, findings); a failed
// field gets a retry button that calls +onRetry(entry)+, unless its answer said a retry cannot help
// (entry.retryable false).
export function markField(entry, state, texts, onRetry) {
	entry.state = state;
	entry.item.dataset.state = state;
	const count = state === "findings" ? entry.result.findings.length : "";
	entry.status.textContent = String(count);
	entry.status.classList.toggle("ellipsis-loading", state === "active");
	const text =
		state === "findings"
			? texts[`state.findings.${I18n.countMapping(count)}`]
			: texts[`state.${state}`];
	entry.stateText.textContent = `, ${text.replace("%{count}", count)}`;
	entry.item.querySelector(".compliance-content-retry")?.remove();

	if (state !== "failed" || entry.retryable === false) return;
	const retry = document.createElement("button");
	retry.type = "button";
	retry.className = "button tiny hollow compliance-content-retry";
	retry.textContent = texts.retry;
	retry.setAttribute("aria-label", `${texts.retry}: ${entry.label}`);
	retry.addEventListener("click", () => onRetry(entry));
	entry.item.append(retry);
}
