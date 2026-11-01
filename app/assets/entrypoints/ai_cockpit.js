// Vite entrypoint for the AI cockpit's start page (/ai_cockpit), which has a layout of its own
// (layouts/data_cycle_core/ai_cockpit.html.erb) and ships nothing of the backend's bundle.
import "../stylesheets/ai_cockpit.scss";
import { Turbo } from "@hotwired/turbo-rails";
import Composer from "../javascripts/ai_cockpit/composer";
import MenuButton from "../javascripts/ai_cockpit/menu_button";
import initThemeSwitch from "../javascripts/ai_cockpit/theme_switch";
import initTileFrames from "../javascripts/ai_cockpit/tile_frames";
import Toasts from "../javascripts/ai_cockpit/toasts";
import initWorkflowRuns from "../javascripts/ai_cockpit/workflow_runs";
import initWorkflows from "../javascripts/ai_cockpit/workflows";

// Turbo loads the tiles' frames, while links and forms navigate as without it - inside the frames
// through the data-turbo="false" of ai_cockpit/show.html.erb
Turbo.session.drive = false;

const composerForm = document.querySelector("[data-ai-cockpit-composer]");
if (composerForm) new Composer(composerForm);

for (const menu of document.querySelectorAll("[data-ai-cockpit-menu]"))
	new MenuButton(menu);

initThemeSwitch(document.querySelector("[data-ai-cockpit-theme-switch]"));

initTileFrames(document.getElementById("ac-tile-error"));

const workflowsFrame = document.getElementById("ai-cockpit-workflows");
if (workflowsFrame) {
	const texts = document.getElementById("ac-toast");
	const toasts = new Toasts(
		document.querySelector("[data-ai-cockpit-toasts]"),
		texts,
	);
	initWorkflows(workflowsFrame, {
		toasts,
		texts,
		runs: initWorkflowRuns(workflowsFrame, { toasts, texts }),
	});
}
