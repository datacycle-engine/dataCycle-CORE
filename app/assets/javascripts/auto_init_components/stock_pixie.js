import PixieHelpers from "../helpers/pixie_helpers";
import { PIXIES, pixieContext } from "../helpers/pixies";

const PIXIE = PIXIES.stock_pixie;

/**
 * The stockPixie's wand on a linked image attribute (#47882) and its dialog. The wand and "Neue
 * Version" each draw an image, "Übernehmen" turns the one shown into an image content whose id goes
 * to the attribute's object browser, which links it on the form's save like an uploaded one. Until
 * then the image lives in this component only: closing the dialog leaves nothing behind.
 *
 * Both requests run through PixieHelpers.run. What differs from a text pixie is that an answer to an
 * older click, or to a dialog closed meanwhile, is dropped (#start), and that every control of the
 * dialog is frozen while a request runs (#hold), since every drawing is billed.
 */
export default class StockPixie {
	static selector = ".stock-pixie-button";
	static className = "dcjs-stock-pixie";
	static messageClass = "stock-pixie-message";

	constructor(element) {
		this.element = element;
		this.context = pixieContext(element);
		this.modal = document.getElementById(this.context.modal);
		this.preview = this.modal?.querySelector(".stock-pixie-preview");
		this.note = this.modal?.querySelector(".stock-pixie-note");
		this.newVersionButton = this.modal?.querySelector(
			".stock-pixie-new-version",
		);
		this.acceptButton = this.modal?.querySelector(".stock-pixie-accept");
		this.controls = [this.note, this.newVersionButton, this.acceptButton];
		this.messenger = PixieHelpers.messenger(
			this.modal?.querySelector(".reveal-body"),
			StockPixie.messageClass,
		);
		// { image, signature } of the image shown, which only an accept sends back
		this.drawn = null;
		this.request = 0;

		this.setup();
	}

	setup() {
		if (!this.acceptButton) return;

		this.element.addEventListener("click", this.openHandler.bind(this));
		this.newVersionButton.addEventListener("click", this.draw.bind(this));
		this.acceptButton.addEventListener("click", this.accept.bind(this));
		$(this.modal).on("closed.zf.reveal", this.reset.bind(this));
	}

	openHandler(event) {
		event.preventDefault();

		$(this.modal).foundation("open");
		this.draw();
	}

	async draw() {
		const current = this.start();
		this.drawn = null;
		this.preview.replaceChildren();
		if (await this.reportFull()) return this.unlock();

		await PixieHelpers.run({
			request: PIXIE.request(this.context, this.note.value),
			cached: PIXIE.cached,
			extract: PIXIE.extract,
			apply: ([drawn]) => current() && this.show(drawn),
			report: (text, type) => current() && this.messenger.report(text, type),
			hold: () => this.hold(current, true),
			emptyKey: PIXIE.emptyKey,
			emptyType: PIXIE.emptyType,
			failedKey: PIXIE.failedKey,
		});
	}

	async accept() {
		if (!this.drawn) return;

		const current = this.start();
		if (await this.reportFull()) return this.unlock();

		await PixieHelpers.run({
			request: PIXIE.acceptRequest(this.context, this.drawn),
			cached: PIXIE.cached,
			extract: PIXIE.acceptExtract,
			// linked even when the dialog was closed meanwhile: the image content exists by now
			apply: (ids) => {
				$(this.objectBrowser()).trigger("dc:import:data", { value: ids });
				$(this.modal).foundation("close");
			},
			report: (text, type) => current() && this.messenger.report(text, type),
			hold: () => this.hold(current),
			emptyKey: PIXIE.failedKey,
			emptyType: "alert",
			failedKey: PIXIE.failedKey,
		});
	}

	objectBrowser() {
		return document.getElementById(this.context.objectBrowser);
	}

	/**
	 * A new request, which every older one's answer gives way to.
	 *
	 * @return [Function] whether that request is still the current one
	 */
	start() {
		const request = ++this.request;
		this.messenger.clear();

		return () => request === this.request;
	}

	/**
	 * An attribute at its maximum would refuse the image, which would then stay an unlinked image
	 * content -- so the object browser's message is shown here, before an image is paid for.
	 *
	 * @return [Promise<Boolean>] whether the attribute is full
	 */
	async reportFull() {
		const browser = $(this.objectBrowser());
		const message = browser.triggerHandler("dc:object_browser:can_add");
		if (!message) return false;

		this.messenger.report(await message, "warning");

		return true;
	}

	/**
	 * Freezes the dialog's controls, and while an image is drawn shows that it is.
	 *
	 * @return [Function] releases them, unless a newer request holds them by now
	 */
	hold(current, drawing = false) {
		for (const control of this.controls) control.disabled = true;
		if (drawing) this.showDrawing(current);

		return () => current() && this.unlock();
	}

	// "Übernehmen" only while an image is shown
	unlock() {
		this.preview.classList.remove("ellipsis-loading");
		if (!this.drawn) this.preview.replaceChildren();

		this.note.disabled = false;
		this.newVersionButton.disabled = false;
		this.acceptButton.disabled = !this.drawn;
	}

	async showDrawing(current) {
		this.preview.classList.add("ellipsis-loading");

		const text = await I18n.translate("feature.stock_pixie.drawing");
		// still drawing: the answer, or #unlock after a refusal, may come before the translation
		if (current() && this.preview.classList.contains("ellipsis-loading"))
			this.preview.textContent = text;
	}

	show(drawn) {
		const image = document.createElement("img");
		image.src = drawn.image;
		image.alt = "";

		this.drawn = drawn;
		this.preview.classList.remove("ellipsis-loading");
		this.preview.replaceChildren(image);
	}

	reset() {
		this.request++;
		this.drawn = null;
		this.note.value = "";
		this.messenger.clear();
		this.unlock();
	}
}
