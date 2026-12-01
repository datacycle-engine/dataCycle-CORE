let modalCount = 0;

// The Foundation reveal both compliancePixie modes open, the field wand and the content check:
// named by the check title from the start, so it is labelled while loading or failing too, with a
// localized close button. +onClosed(modal)+ runs when Foundation closes it; the caller then
// removes it with removeComplianceModal.
export function openComplianceModal({
	title,
	closeLabel,
	className = "",
	body = "",
	footer = "",
	onClosed,
}) {
	const modal = document.createElement("div");
	const titleId = `compliance-pixie-title-${++modalCount}`;
	modal.className = `reveal compliance-pixie-reveal ${className}`.trim();
	modal.setAttribute("data-reveal", "");
	modal.setAttribute("data-multiple-opened", "true");
	modal.setAttribute("data-initial-state", "open");
	modal.setAttribute("aria-labelledby", titleId);
	// static markup; title and label are set as text below
	modal.innerHTML = `<button class="close-button" data-close type="button"><span aria-hidden="true">&times;</span></button><div class="reveal-header"></div><div class="reveal-body">${body}</div>${footer}`;
	modal.querySelector(".close-button").setAttribute("aria-label", closeLabel);
	const header = modal.querySelector(".reveal-header");
	header.id = titleId;
	header.textContent = title;

	$(modal).on("closed.zf.reveal", () => onClosed(modal));
	document.body.append(modal);
	return modal;
}

export function removeComplianceModal(modal) {
	$(modal).off("closed.zf.reveal");
	(modal.closest(".reveal-overlay") || modal).remove();
}

// Replaces the modal's body with one message; an alert carries the class the server frame's
// errors carry too.
export function showComplianceMessage(modal, text, type = "alert") {
	const callout = document.createElement("div");
	callout.className = `callout ${type}${type === "alert" ? " compliance-pixie-error" : ""}`;
	callout.textContent = text;
	modal.querySelector(".reveal-body").replaceChildren(callout);
}
