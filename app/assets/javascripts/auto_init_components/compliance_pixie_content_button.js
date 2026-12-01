import {
	fieldEntry,
	markField,
} from "../components/compliance_content_field.js";
import {
	openComplianceModal,
	removeComplianceModal,
	showComplianceMessage,
} from "../components/compliance_pixie_modal.js";
import ComplianceReview from "../components/compliance_review";
import checkQueue from "../helpers/compliance_check_queue.js";
import {
	applyEntries,
	outcomeCallout,
	selectedEntries,
} from "../helpers/compliance_content_apply.js";
import complianceContentTexts from "../helpers/compliance_content_texts.js";

// One check entry in the content header's dataPixies dropdown: lists the content's checkable
// fields (an authorized Turbo frame), checks each from its stored value and applies every selected
// final text in one request. Checks run two at a time, with progress and a retry per field.
//
// Each modal opening is a session: closing it stops scheduling, and answers that arrive for an
// earlier session are dropped. Requests go out without automatic retries; every resend of a check
// is another paid model call, and a field that failed offers its own retry.
export default class CompliancePixieContentButton {
	static selector = ".compliance-pixie-content-button";
	static className = "dcjs-compliance-pixie-content-button";

	constructor(element) {
		this.element = element;
		this.session = 0;
		this.element.addEventListener("click", this.open.bind(this));
	}

	async open(event) {
		event.preventDefault();
		const session = ++this.session;
		this.texts = await complianceContentTexts();
		if (session !== this.session) return;

		this.entries = [];
		this.current = null;
		this.settled = 0;
		this.applied = false;
		this.done = false;
		this.modal = this.buildModal(session);

		const fields = await this.loadFields(session);
		if (!this.active(session) || !fields) return;
		this.start(session, fields);
	}

	active(session) {
		return session === this.session && this.modal?.isConnected;
	}

	buildModal(session) {
		const modal = openComplianceModal({
			title: this.element.dataset.checkTitle,
			closeLabel: this.texts.close,
			className: "large compliance-pixie-content",
			body: `<p class="compliance-content-progress" aria-live="polite"></p>
				<div class="compliance-content-result" role="status"></div>
				<div class="compliance-content-layout">
					<ol class="compliance-content-fields no-bullet"></ol>
					<div class="compliance-content-detail"></div>
				</div>`,
			footer:
				'<div class="reveal-footer buttons"><button type="button" class="button success compliance-content-apply" disabled><i class="fa fa-check" aria-hidden="true"></i><span></span></button></div>',
			onClosed: (closed) => this.close(closed),
		});
		const apply = modal.querySelector(".compliance-content-apply");
		apply.querySelector("span").textContent = this.texts.apply;
		apply.addEventListener("click", () => this.apply(session));
		return modal;
	}

	// Closing ends the session; nothing is applied and pending checks are not started.
	close(modal) {
		if (this.modal === modal) {
			this.session += 1;
			for (const entry of this.entries || []) entry.review?.destroy();
			this.entries = [];
			this.modal = null;
		}
		removeComplianceModal(modal);
		if (this.applied) window.location.reload();
	}

	// The listing of the translation shown now: the page switches translations in place, and
	// AttributeLocaleSwitcher keeps the button's data-locale on the one shown.
	frameUrl() {
		const url = new URL(this.element.dataset.frameUrl, window.location.href);
		url.searchParams.set("locale", this.element.dataset.locale);
		return url;
	}

	// A failure without an error code is a failed load, not a content without fields: a 500, or an
	// expired session, whose redirect to the login page fetch follows to a 200.
	async loadFields(session) {
		try {
			const response = await fetch(this.frameUrl(), {
				headers: { Accept: "text/html", "Turbo-Frame": "compliance_pixie" },
				credentials: "same-origin",
			});
			const html = await response.text();
			if (!this.active(session)) return null;

			const frame = new DOMParser().parseFromString(html, "text/html");
			const error = frame.querySelector("[data-error-code]");
			if (error) {
				this.showMessage(error.textContent.trim(), "alert");
				return null;
			}
			if (!response.ok || response.redirected) {
				this.showMessage(this.texts.failed, "alert");
				return null;
			}
			const list = frame.querySelector(".compliance-pixie-fields");
			if (!list) {
				this.showMessage(this.texts.no_fields);
				return null;
			}

			this.thingId = list.dataset.thingId;
			this.locale = list.dataset.locale;
			return [...list.querySelectorAll(".compliance-pixie-field")].map(
				(item) => ({
					label: item.textContent.trim(),
					field: JSON.parse(item.dataset.field),
					editable: item.dataset.editable === "true",
				}),
			);
		} catch (_error) {
			if (this.active(session)) this.showMessage(this.texts.failed, "alert");
			return null;
		}
	}

	showMessage(text, type = "") {
		showComplianceMessage(this.modal, text, type);
	}

	start(session, fields) {
		const list = this.modal.querySelector(".compliance-content-fields");
		this.entries = fields.map((field) =>
			fieldEntry(field, list, (entry) => this.show(entry)),
		);

		this.queue = checkQueue((entry) => this.check(entry), {
			isCancelled: () => !this.active(session),
			onSettled: (entry, outcome) => this.settle(entry, outcome),
		});
		this.updateProgress();
		this.schedule(this.entries);
	}

	schedule(entries) {
		for (const entry of entries) this.mark(entry, "pending");
		this.queue.add(entries);
	}

	settle(entry, outcome) {
		this.settled += 1;
		if (outcome.status === "fulfilled") {
			entry.result = outcome.value;
			this.mark(entry, outcome.value.state);
		} else {
			const error = outcome.reason?.responseBody?.error;
			entry.error = error?.message || this.texts.failed;
			// a wrong key or used-up credits answer retryable: false; a lost connection says nothing
			entry.retryable = error?.retryable !== false;
			this.mark(entry, "failed");
		}
		this.updateProgress();
		// the first answer opens itself; the open field shows its own answer once it arrives
		if (!this.current || this.current === entry) this.show(entry);
	}

	// No text: the server reads the stored value itself, so the check sees what apply compares.
	check(entry) {
		this.mark(entry, "active");
		// an open queued field starts its dots moving now
		if (this.current === entry) this.show(entry);
		return DataCycle.httpRequest(
			this.element.dataset.checkUrl,
			{
				method: "POST",
				body: {
					thing_id: this.thingId,
					field: entry.field,
					locale: this.locale,
					check: this.element.dataset.check,
				},
			},
			0,
		);
	}

	mark(entry, state) {
		markField(entry, state, this.texts, (failed) => this.retry(failed));
	}

	// The retry button goes away with the failed state; focus moves to the field it retried.
	retry(entry) {
		this.settled -= 1;
		entry.error = null;
		this.updateProgress();
		this.schedule([entry]);
		entry.button.focus();
		if (this.current === entry) this.show(entry);
	}

	updateProgress() {
		this.modal.querySelector(".compliance-content-progress").textContent =
			this.texts.progress
				.replace("%{done}", this.settled)
				.replace("%{total}", this.entries.length);
		this.updateApply();
	}

	// One review per field, kept while navigating so selections survive switching fields.
	async show(entry) {
		this.current = entry;
		const detail = this.modal.querySelector(".compliance-content-detail");
		for (const other of this.entries) {
			other.item.classList.toggle("active", other === entry);
			if (other === entry) other.button.setAttribute("aria-current", "true");
			else other.button.removeAttribute("aria-current");
		}
		for (const pane of detail.children) pane.hidden = pane !== entry.pane;

		if (entry.pane) return;
		if (!entry.result) {
			const message = document.createElement("div");
			// moving dots only while the check runs; a queued field waits like its row
			message.className = `callout ${entry.error ? "alert" : entry.state === "active" ? "ellipsis-loading" : ""}`;
			message.textContent = entry.error || this.texts.pending;
			detail.replaceChildren(
				...[...detail.children].filter((pane) => pane.dataset.review),
				message,
			);
			return;
		}

		entry.pane = document.createElement("div");
		entry.pane.dataset.review = "true";
		for (const pane of [...detail.children])
			if (!pane.dataset.review) pane.remove();
		detail.append(entry.pane);
		entry.review = await new ComplianceReview(entry.pane, entry.result, {
			title: entry.label,
			actions: false,
			onChange: () => this.updateApply(),
		}).render();
		// another field may have been opened while this one rendered
		entry.pane.hidden = this.current !== entry;
		this.updateApply();
	}

	// After a successful apply the stored values have changed, so a second apply would only skip
	// every field as stale; the button stays disabled until the page reloads on close.
	updateApply() {
		const button = this.modal?.querySelector(".compliance-content-apply");
		if (button)
			button.disabled = this.done || selectedEntries(this.entries).length === 0;
	}

	async apply(session) {
		const entries = selectedEntries(this.entries);
		if (!entries.length) return;

		const button = this.modal.querySelector(".compliance-content-apply");
		const result = this.modal.querySelector(".compliance-content-result");
		button.disabled = true;

		try {
			const response = await applyEntries(this.element.dataset.applyUrl, {
				locale: this.locale,
				check: this.element.dataset.check,
				entries,
			});
			if (!this.active(session)) return;

			this.done = true;
			this.applied ||= response.applied.length > 0;
			result.replaceChildren(
				outcomeCallout(response, this.entries, this.texts),
			);
		} catch (error) {
			if (!this.active(session)) return;
			const callout = document.createElement("div");
			callout.className = "callout alert";
			callout.textContent =
				error.responseBody?.error?.message || this.texts.failed;
			result.replaceChildren(callout);
			button.disabled = false;
		}
	}
}
