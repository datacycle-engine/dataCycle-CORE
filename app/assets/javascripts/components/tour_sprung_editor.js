import isEmpty from "lodash/isEmpty";
import pick from "lodash/pick";
import { withMaptoolkitApiKey } from "../helpers/maptoolkit_api_key";
import MtkAdditionalValuesFilterControl from "./map_controls/mtk_additional_values_filter_control";
import UndoRedoControl from "./map_controls/mtk_maplibre_undo_redo_control";
import MapLibreGlEditor from "./maplibre_gl_editor";

const mtkVersion = "10.0.1";
const mtkLibrary = [`https://static.maptoolkit.net/mtk/v${mtkVersion}/mtk.js`];
const defaultMtkScripts = [
	`https://static.maptoolkit.net/mtk/v${mtkVersion}/mtk.css`,
	`https://static.maptoolkit.net/mtk/v${mtkVersion}/editor-gui.css`,
	`https://static.maptoolkit.net/mtk/v${mtkVersion}/editor-gui.js`,
];
const mtkElevationProfile = [
	`https://static.maptoolkit.net/mtk/v${mtkVersion}/elevationprofile.css`,
	`https://static.maptoolkit.net/mtk/v${mtkVersion}/elevationprofile.js`,
];

class TourSprungEditor extends MapLibreGlEditor {
	constructor(container) {
		super(container);

		this.credentials = this.mapOptions.credentials;
		this.routeMarkers = [];
		this.highlightedFeatures;
		this.mtkMap;
		this.feature = this.value;
		this.featurePolyLine;
		this.editorGui;
		this.draggingMarker;
		this.showElevationProfile = this.$container.data("elevationProfile");
		this.elevationProfile;
		this.elevationProfilePromise;
	}
	static isAllowedType(type, readonly) {
		return !readonly && type?.includes("LineString");
	}
	setup() {
		this.setZoomMethod();

		this.loadExtenalScripts()
			.then(this.initMap.bind(this))
			.catch((e) => {
				console.error("failed to load MapToolKit!", e);
			});
	}
	async loadExtenalScripts() {
		await this._loadAssets(mtkLibrary);
		await this._loadAssets(defaultMtkScripts);
	}
	_cspNonce() {
		return document
			.querySelector("meta[name='csp-nonce']")
			?.getAttribute("content");
	}
	_loadScript(src) {
		if (document.querySelector(`script[src="${src}"]`))
			return Promise.resolve();

		return new Promise((resolve, reject) => {
			const script = document.createElement("script");
			script.src = src;
			script.async = false;

			const nonce = this._cspNonce();
			if (nonce) script.setAttribute("nonce", nonce);

			script.onload = () => resolve();
			script.onerror = (event) => reject(event);
			document.head.appendChild(script);
		});
	}
	_loadStyle(href) {
		if (document.querySelector(`link[rel="stylesheet"][href="${href}"]`))
			return Promise.resolve();

		return new Promise((resolve, reject) => {
			const link = document.createElement("link");
			link.rel = "stylesheet";
			link.href = href;
			link.onload = () => resolve();
			link.onerror = (event) => reject(event);
			document.head.appendChild(link);
		});
	}
	async _loadAssets(urls = []) {
		for (const url of urls) {
			if (url.endsWith(".css")) {
				await this._loadStyle(url);
			} else {
				await this._loadScript(url);
			}
		}
	}
	_styleControlWithOptions() {
		const controlConfig = {};

		if (this.mapOptions.maptypes)
			controlConfig.maptypes = this.mapOptions.maptypes.map((v) => ({
				...v,
				image: withMaptoolkitApiKey(v.image, this.credentials?.api_key),
			}));
		if (this.mapOptions.maplayers)
			controlConfig.layers = this.mapOptions.maplayers.map((v) => {
				v.value = new MTK.StyleLayer(v.value);
				return v;
			});

		return new MTK.StyleControl(controlConfig);
	}
	initMap() {
		this.maplibreGl = window.maplibregl;
		this.parseInitialFeatures();

		MTK.init({
			apiKey: this.credentials.api_key,
			language: DataCycle.uiLocale,
		}).createMap(
			this.containerId,
			{
				map: {
					mapType: this.mapOptions.maptype || "toursprung-terrain",
					location: pick(this.defaultOptions, ["center", "zoom", "bounds"]),
					controls: [],
				},
			},
			this.configureMap.bind(this),
		);
		this.initEventHandlers();
	}
	_setElevationProfileFromFeature() {
		this.elevationProfilePromise = (async () => {
			if (!this.elevationProfile) await this._renderElevationProfile();

			// MTK's setPolyline() logs an error for polylines with fewer than two
			// points or zero length (e.g. a just-cleared or empty route).
			const lngLats = this.featurePolyLine?.lngLats;
			if (
				!lngLats ||
				lngLats.length < 2 ||
				this.featurePolyLine.getDistance() === 0
			)
				return;

			return new Promise((resolve, _reject) => {
				this.elevationProfile.setPolyline(this.featurePolyLine, () =>
					resolve(),
				);
			});
		})();
	}
	async configureMap(map) {
		this.mtkMap = map;
		this.map = this.mtkMap.gl;

		this.configureScrolling();

		if (this.mapOptions.i18n)
			MTK.i18n = Object.assign({}, this.mapOptions.i18n);

		this.configureEditor();

		if (this.value) await this.drawInitialRoute();
		this.initMtkEvents();

		this.drawAdditionalFeatures();
	}
	initMtkEvents() {
		this._disableScrollingOnMapOverlays();
		this.initMouseWheelZoom();

		MTK.event.addListener(this.editorGui.editor, "update", () => {
			this.featurePolyLine = this.editorGui.editor.getPolyline();
			this.feature = this.editorGui.editor.exportGeoJSON().features[0];

			this.setHiddenFieldValue(this.feature);

			if (this.showElevationProfile || this.elevationProfile)
				this._setElevationProfileFromFeature();
		});

		this.mtkMap.on("maptypechanged", (_event) => {
			this.renderedLayers = {};
			this.renderedPopupLayers = [];
			this.drawAdditionalFeatures();
			this._changeMtkLineStyle();
		});
	}
	async drawInitialRoute() {
		const geojsonPromise = new Promise((resolve, reject) => {
			this.editorGui.editor.loadGeoJSON(
				this._createFeatureCollection([this.value]),
				(err, geojson) => {
					if (err) reject(err);
					resolve(geojson);
				},
			);
		});

		await geojsonPromise;

		this.featurePolyLine = this.editorGui.editor.getPolyline();
	}
	// the inherited updateFeature() drives MapboxDraw (this.draw), which the
	// MapToolKit editor does not use. Clear the current route, then load the
	// imported feature into the MTK editor instead; its "update" event (see
	// initMtkEvents) then syncs the hidden field, polyline and elevation profile.
	updateFeature(geoJson) {
		this.editorGui.editor.reset();
		this.feature = geoJson;

		this.editorGui.editor.loadGeoJSON(
			this._createFeatureCollection([geoJson]),
			(err) => {
				if (err) {
					console.error("failed to import data into MapToolKit editor!", err);
					return;
				}

				this.updateMapPosition();
			},
		);
	}
	iconOptions(type = "default", hover = false, color = "default") {
		const iconId = `marker-icon-${type}-${color}-${
			hover ? "hovered" : "not-hovered"
		}`;

		const imageUrl = this.icons[type].interpolate({
			color: escape(this.colors[color]),
			strokeColor: escape(this.colors[hover ? "white" : color]),
			opacity: hover ? 1 : 0.9,
		});

		if (this.map.hasImage(iconId)) return iconId;

		let customIcon = new Image(21, 33);
		customIcon.onload = () => {
			if (this.map.hasImage(iconId)) {
				customIcon = null;
				return;
			}

			this.map.addImage(iconId, customIcon);
		};
		customIcon.src = imageUrl;

		return iconId;
	}
	lineStyle(options = {}) {
		return Object.assign(
			{
				color: this.colors.default,
				opacity: 1,
				width: 5,
			},
			options,
		);
	}
	extendEditorInterface() {
		const uploadable = this.uploadable;

		class CustomEditorInterface extends MTK.EditorInterface {
			_replacefileUploadControl(parent, b) {
				const mtkImport = parent.querySelector(".mtk-editor-import");

				if (uploadable) {
					this.editor.loadFile = function ($input) {
						this.uploadFile($input, (_err, d) => {
							this.setWaypoints(d.waypoints);

							if (d.bounds) b.fitBounds(d.bounds, { padding: 50 });
						});
					};

					const el = document.createElement("button");
					el.className = "dc-mtk-button dc-mtk-import-gpx";

					el.addEventListener("click", (event) => {
						event.preventDefault();
						event.stopImmediatePropagation();

						event.currentTarget.parentElement
							.querySelector('input[type="file"]')
							.click();
					});

					const input = document.createElement("input");
					input.setAttribute("type", "file");
					input.setAttribute("hidden", true);
					input.setAttribute("accept", ".gpx,.kml,.geojson");
					input.addEventListener("change", (event) => {
						event.preventDefault();
						event.stopImmediatePropagation();

						this.editor.loadFile(event.currentTarget);
					});

					while (mtkImport.firstChild) {
						mtkImport.firstChild.remove();
					}

					mtkImport.appendChild(input);
					mtkImport.appendChild(el);
				} else {
					mtkImport.remove();
				}
			}
			onAdd(b) {
				const container = super.onAdd(b);
				const buttons = container.querySelectorAll(".mtk-editor-button");

				for (let i = 0; i < buttons.length; ++i) {
					buttons[i].addEventListener("click", (event) => {
						event.preventDefault();
					});
				}

				this._replacefileUploadControl(container, b);

				return container;
			}
		}

		this.extendedEditorInterface = CustomEditorInterface;
	}
	_captureClickEvents() {
		const mapBoxControls = this.$container
			.get(0)
			.querySelectorAll(".maplibregl-ctrl");
		for (const control of mapBoxControls) {
			control.addEventListener("click", (event) => {
				event.preventDefault();
			});
		}
	}
	_changeMtkLineStyle() {
		const waypointLayerDefinition = this.editorGui.editor
			.getLayerDefinitions()
			.find((v) => v.type === "symbol");
		const waypointLayerId = waypointLayerDefinition?.id;

		if (waypointLayerId) {
			this.map.setLayoutProperty(waypointLayerId, "icon-size", [
				"case",
				["==", ["get", "icon"], "end"],
				0.8,
				["==", ["get", "icon"], "start"],
				0.7,
				0.5,
			]);
		}

		this.editorGui.editor.outline.width = 0;
		Object.assign(this.editorGui.editor.line, this.lineStyle());
		Object.assign(this.editorGui.editor.dashedLine, this.lineStyle());
	}
	async _renderElevationProfile() {
		if (!this.elevationProfile) await this._loadAssets(mtkElevationProfile);

		this.elevationProfile = new MTK.ElevationProfile();
		this.elevationProfile._container
			.querySelector("rect.mtk-elevation-close")
			.dispatchEvent(new Event("click"));
		if (this.showElevationProfile) this.elevationProfile.addTo(this.mtkMap);
	}
	configureEditor() {
		this.map.addControl(new maplibregl.NavigationControl(), "bottom-left");
		new MTK.GeocoderControl().addTo(this.mtkMap, "top-right");
		this.map.addControl(new maplibregl.FullscreenControl(), "top-right");
		this._styleControlWithOptions().addTo(this.mtkMap, "bottom-right");

		this.extendEditorInterface();
		this._captureClickEvents();

		const options = { editor: {} };
		if (this.mapOptions.editor_default_routing)
			options.editor.routeType = this.mapOptions.editor_default_routing;

		this.editorGui = new this.extendedEditorInterface(options).addTo(
			this.mtkMap,
		);

		this.map.addControl(new UndoRedoControl(this), "top-left");

		if (!isEmpty(this.additionalValuesOverlay))
			this.initAdditionalValuesControls();

		this._changeMtkLineStyle();
	}
	initAdditionalValuesControls() {
		this.map.addControl(new MtkAdditionalValuesFilterControl(this), "top-left");
	}
}

export default TourSprungEditor;
