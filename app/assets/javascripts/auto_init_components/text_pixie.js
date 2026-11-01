import escapeHtml from "lodash/escape.js";
import BusyButtons from "../helpers/busy_buttons";
import CalloutHelpers from "../helpers/callout_helpers";
import PixieHelpers from "../helpers/pixie_helpers";
import { PIXIES, pixieContext } from "../helpers/pixies";

/**
 * The wand of a pixie that writes one text attribute, and the editor next to it it writes into:
 * the imageDescriptionPixie (#47881) fills ALT text, title or caption of an image from its
 * annotation, the descriptionPixie (#47878) teaser or long text of a content from its data. Saving
 * is the form's job; a pixie never persists anything itself.
 *
 * One component per button, because the button is what carries the request context, and its
 * data-pixie names the descriptor in PIXIES that says what it asks for.
 */
export default class TextPixie {
	static selector = ".text-pixie-button";
	static className = "dcjs-text-pixie";
	static messageClass = "text-pixie-message";

	constructor(element) {
		this.element = element;
		this.pixie = PIXIES[element.dataset.pixie];
		this.formElement = element.closest(".form-element");
		this.context = pixieContext(element);
		this.messenger = PixieHelpers.messenger(
			this.formElement,
			TextPixie.messageClass,
		);

		this.setup();
	}

	setup() {
		this.element.addEventListener("click", this.clickHandler.bind(this));
	}

	clickHandler(event) {
		event.preventDefault();
		this.suggest();
	}

	async suggest() {
		const editor = PixieHelpers.editorsIn(this.formElement);
		if (!this.pixie || !editor?.length) return;

		this.messenger.clear();

		await PixieHelpers.run({
			request: this.pixie.request(this.context),
			cached: this.pixie.cached,
			// the service keys every text per locale and the form edits one locale at a time, so
			// only the locale this editor belongs to is applied
			extract: (payload) => this.pixie.extract(payload, this.context),
			// no force: an attribute that already holds text asks before it is replaced, the same
			// way every other import into an editor does
			apply: ([suggestion]) =>
				editor.trigger("dc:import:data", { value: suggestion.value }),
			// a pixie whose messages are about the whole content rather than one editor reports at the
			// top of the window, as a save does; the toast sets its text as HTML, so it is escaped
			report: this.pixie.toast
				? (text, type) => CalloutHelpers.show(escapeHtml(text), type)
				: this.messenger.report,
			hold: () => BusyButtons.hold(this.element),
			emptyKey: this.pixie.emptyKey,
			emptyType: this.pixie.emptyType,
			failedKey: this.pixie.failedKey,
		});
	}
}
