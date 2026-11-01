export default class TurboFrameEvents {
	static selector = "turbo-frame";
	static className = "dcjs-turbo-frame-events";
	constructor(element) {
		this.element = element;

		this.element.addEventListener(
			"turbo:fetch-request-error",
			this.#handleFetchError.bind(this),
		);
		this.element.addEventListener(
			"turbo:frame-missing",
			this.#handleFetchError.bind(this),
		);
	}

	async #handleFetchError(event) {
		event.preventDefault();

		// a frame that only adds to the page (data-silent-errors) disappears instead of showing an
		// error: an expired session or a missing content must not leave a broken block behind
		if ("silentErrors" in this.element.dataset) {
			this.element.innerHTML = "";
			return;
		}

		this.element.innerHTML = `<div class="remote-render-error">${await I18n.translate(
			"frontend.remote_render.error",
		)}<button is="turbo-frame-reload-button" class="remote-reload-link"><i class="fa fa-repeat" aria-hidden="true"></i> ${await I18n.t(
			"frontend.remote_render.reload",
		)}</button></div>`;
	}
}
