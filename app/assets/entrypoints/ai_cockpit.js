// Vite entrypoint for the AI cockpit's start page (/ai_cockpit), which has a layout of its own
// (layouts/data_cycle_core/ai_cockpit.html.erb) and ships nothing of the backend's bundle.
import "../stylesheets/ai_cockpit.scss";
import { Turbo } from "@hotwired/turbo-rails";
import Composer from "../javascripts/ai_cockpit/composer";
import initComposerDock from "../javascripts/ai_cockpit/composer_dock";
import initComposerFocus from "../javascripts/ai_cockpit/composer_focus";
import initGaugeSweep from "../javascripts/ai_cockpit/gauge_sweep";
import initGlanceRise from "../javascripts/ai_cockpit/glance_rise";
import MenuButton from "../javascripts/ai_cockpit/menu_button";
import initThemeSwitch from "../javascripts/ai_cockpit/theme_switch";
import initTileFrames from "../javascripts/ai_cockpit/tile_frames";
import Toasts from "../javascripts/ai_cockpit/toasts";
import initWorkflowRuns from "../javascripts/ai_cockpit/workflow_runs";
import initWorkflows from "../javascripts/ai_cockpit/workflows";
import initWorkflowsView from "../javascripts/ai_cockpit/workflows_view";

// Turbo loads the tiles' frames, while links and forms navigate as without it - inside the frames
// through the data-turbo="false" of ai_cockpit/show.html.erb
Turbo.session.drive = false;

const composerForm = document.querySelector("[data-ai-cockpit-composer]");
if (composerForm) new Composer(composerForm);
initComposerFocus(composerForm);
initComposerDock(
	document.querySelector("[data-ai-cockpit-dock]"),
	composerForm,
);

// A menu works once per element: the workflows tile brings menus of its own in each answer of its
// frame, while its reloads morph those it already had and keep their listeners.
const menus = new WeakSet();
const initMenus = (within) => {
	for (const menu of within.querySelectorAll("[data-ai-cockpit-menu]")) {
		if (menus.has(menu)) continue;
		menus.add(menu);
		new MenuButton(menu);
	}
};
initMenus(document);

initThemeSwitch(document.querySelector("[data-ai-cockpit-theme-switch]"));

initGlanceRise(document.getElementById("ac-glance"));
initGaugeSweep(document.querySelector(".ac-tiles"));

initTileFrames(document.getElementById("ac-tile-error"));

const workflowsFrame = document.getElementById("ai-cockpit-workflows");
if (workflowsFrame) {
	const texts = document.getElementById("ac-toast");
	const toasts = new Toasts(
		document.querySelector("[data-ai-cockpit-toasts]"),
		texts,
	);
	workflowsFrame.addEventListener("turbo:frame-render", () =>
		initMenus(workflowsFrame),
	);
	initWorkflowsView(workflowsFrame);
	initWorkflows(workflowsFrame, {
		toasts,
		texts,
		runs: initWorkflowRuns(workflowsFrame, { toasts, texts }),
	});
}
