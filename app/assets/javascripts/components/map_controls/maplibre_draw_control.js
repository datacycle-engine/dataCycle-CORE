class MaplibreDrawControl {
	constructor(opts) {
		this.editor = opts.editor;
		this.draw = opts.draw;
		this.container;
		this.availableControls = [
			{
				key: "trash",
				action: this.trashControl.bind(this),
				class: "mapbox-gl-draw_trash maplibregl-draw_trash",
			},
			{
				key: "draw_point",
				action: this.drawModeControl.bind(this, "draw_point"),
				class: "mapbox-gl-draw_point maplibregl-draw_point",
			},
			{
				key: "draw_line_string",
				action: this.drawModeControl.bind(this, "draw_line_string"),
				class: "mapbox-gl-draw_line maplibregl-draw_line",
			},
			{
				key: "draw_line_string_auto",
				action: this.drawModeControl.bind(this, "draw_line_string_auto"),
				class: "mapbox-gl-draw_line_auto maplibregl-draw_line_auto",
			},
			{
				key: "draw_line_string_bicycle",
				action: this.drawModeControl.bind(this, "draw_line_string_bicycle"),
				class: "mapbox-gl-draw_line_bicycle maplibregl-draw_line_bicycle",
			},
			{
				key: "draw_line_string_pedestrian",
				action: this.drawModeControl.bind(this, "draw_line_string_pedestrian"),
				class: "mapbox-gl-draw_line_pedestrian maplibregl-draw_line_pedestrian",
			},
			{
				key: "draw_polygon",
				action: this.drawModeControl.bind(this, "draw_polygon"),
				class: "mapbox-gl-draw_polygon maplibregl-draw_polygon",
			},
		];
		this.controls = this.availableControls.filter((v) =>
			opts.controls.includes(v.key),
		);
	}
	onAdd(map) {
		this.map = map;

		this.map.on("draw.modechange", (event) => {
			this.setActiveButton(event.mode);
		});

		this.container = this.draw.onAdd(map);
		this.container.classList.add("maplibregl-ctrl", "maplibregl-ctrl-group");

		for (const btn of this.controls) this.addButton(btn);

		return this.container;
	}
	onRemove(map) {
		for (const btn of this.controls) this.removeButton(btn);

		this.map = undefined;
		this.draw.onRemove(map);
	}

	addButton(opt) {
		const button = document.createElement("button");
		button.className = `mapbox-gl-draw_ctrl-draw-btn maplibregl-draw_ctrl-draw-btn dc-map-control-button ${opt.key} ${opt.class}`;
		button.type = "button";
		if (opt.key === this.draw.getMode()) button.classList.add("active");

		I18n.translate(`frontend.map.buttons.${opt.key}`).then((text) => {
			button.title = text;
		});
		button.addEventListener("click", opt.action);

		opt.el = button;

		this.container.appendChild(button);
	}
	removeButton(opt) {
		opt.el.removeEventListener("click", opt.action);
		opt.el.remove();
	}
	setActiveButton(key) {
		for (const btn of this.container.getElementsByClassName(
			"dc-map-control-button",
		))
			btn.classList.remove("active");

		if (key)
			this.container
				.querySelector(`.dc-map-control-button.${key}`)
				?.classList.add("active");
	}
	/**
	 * Deletes the selected vertices, or the selected feature when no vertex is selected.
	 *
	 * After deleting vertices the editor stays in direct_select on the same route, so the next
	 * click selects further vertices; resetting to simple_select would leave the whole route
	 * selected, and a second trash click would then delete the entire route.
	 *
	 * @param {MouseEvent} e the click on the trash button
	 */
	trashControl(e) {
		e.preventDefault();
		e.stopPropagation();

		const deletesVertices =
			this.editor.draw.getMode() === "direct_select" &&
			this.editor.draw.getSelectedPoints().features.length > 0;

		this.editor.draw.trash();

		if (deletesVertices && this.editor.draw.getMode() === "direct_select")
			return;

		this.editor.changeDrawMode();
	}
	drawModeControl(m, e) {
		e.preventDefault();
		e.stopPropagation();

		if (this.editor.additionalValuesFilterControl?.enabled) return;

		const previousMode = this.editor.draw.getMode();
		// temporarily change mode to simple_select to disable active drawing mode
		if (previousMode !== "simple_select")
			this.editor.draw.changeMode("simple_select", {}, { silent: true });

		const { mode, options } = this.editor.getMapDrawMode(m);
		this.editor.draw.changeMode(mode, options);
		this.map.fire("draw.modechange", { mode: mode });

		this.setActiveButton(mode);
	}
}

export default MaplibreDrawControl;
