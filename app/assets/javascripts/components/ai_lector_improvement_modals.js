// The three reveals of an improvement (context, comparison, refinement): their lazy turbo frames,
// opening, closing and resetting them. The state machine of AiLectorImprovementButton decides when;
// mixed into AiLectorImprovementButton.prototype.
const AiLectorImprovementModals = {
	setupOverlays() {
		this.setupModal(this.contextModal, this.initContextModal.bind(this));
		this.setupModal(this.diffModal, this.initDiffModal.bind(this));
		this.setupModal(this.finetuneModal, this.initFinetuneModal.bind(this));
	},

	setupModal(modal, initFunction) {
		if (!modal) return;

		modal.addEventListener("turbo:frame-load", initFunction);

		$(modal).on("closed.zf.reveal", this.closeModalHandler.bind(this));
	},

	initDiffModal() {
		this.diffForm = this.diffModal.querySelector(".ai-lector-diff-form");
		this.diffContainer = this.diffModal.querySelector(
			".ai-lector-diff-content",
		);

		this.diffForm.addEventListener("submit", this.acceptHandler.bind(this));
		this.diffModal
			.querySelector(".ai-lector-finetune-button")
			?.addEventListener("click", this.finetuneHandler.bind(this));
	},

	resetDiffModal() {
		this.diffContainer.classList.add("ellipsis-loading");
		DataCycle.disableElement(this.diffForm);

		I18n.t("feature.ai_lector.diff.thinking").then((text) => {
			this.diffContainer.textContent = text;
		});
	},

	initFinetuneModal() {
		this.finetuneForm = this.finetuneModal.querySelector(
			".ai-lector-finetune-form",
		);

		this.finetuneForm.addEventListener(
			"submit",
			this.submitFeedbackHandler.bind(this),
		);
	},

	initContextModal() {
		this.contextForm = this.contextModal.querySelector(
			".ai-lector-context-form",
		);

		this.contextForm.addEventListener(
			"submit",
			this.submitContextHandler.bind(this),
		);
	},

	closeModalHandler(_event) {
		if (!this.state.inTransition) this.state.transition("reset");
	},

	resetModal(modal) {
		this.streamId = null;

		if (modal.querySelector("form")) {
			for (const form of modal.querySelectorAll("form")) {
				form.reset();
				DataCycle.enableElement(form);
			}
		}
	},

	waitForModal(modal) {
		return new Promise((resolve) => {
			if (modal.hasAttribute("complete")) {
				resolve();
			} else {
				modal.addEventListener(
					"turbo:frame-load",
					() => {
						resolve();
					},
					{ once: true },
				);
			}
		});
	},

	showModal(modal) {
		const $modal = $(modal);
		if (typeof $modal.foundation === "function") $modal.foundation("open");

		return this.waitForModal(modal);
	},

	hideModal(modal) {
		this.resetModal(modal);
		const $modal = $(modal);
		if (typeof $modal.foundation === "function") $modal.foundation("close");
	},

	async showDiffLoadingOverlay() {
		await this.showModal(this.diffModal);
		this.resetDiffModal();
	},
};

export default AiLectorImprovementModals;
