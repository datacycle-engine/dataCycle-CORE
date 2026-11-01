// The map appends credentials.api_key to the maptoolkit urls of default_map_position.yml. A url
// with a query string takes the key with `&`: after a second `?`, a url parser would read
// `zoom` as "12?api_key=…" and find no key.
import assert from "node:assert/strict";
import { test } from "node:test";
import { withMaptoolkitApiKey } from "../../app/assets/javascripts/helpers/maptoolkit_api_key.js";

const apiKey = "test-key";
const style = "https://styles.maptoolkit.net/vorarlberg/VT-Sommer.json";
const thumbnail =
	"https://staticmap.maptoolkit.net/?maptype=toursprung-terrain&size=166x166&zoom=12";

test("the key starts the query string of a maptoolkit url without one", () => {
	assert.equal(
		withMaptoolkitApiKey(style, apiKey),
		`${style}?api_key=test-key`,
	);
});

test("the key joins the query string a maptoolkit url already carries", () => {
	assert.equal(
		withMaptoolkitApiKey(thumbnail, apiKey),
		`${thumbnail}&api_key=test-key`,
	);
});

test("a maptoolkit url that already carries a key keeps it as configured", () => {
	const url = `${thumbnail}&api_key=configured-key`;

	assert.equal(withMaptoolkitApiKey(url, apiKey), url);
});

test("a url of another host gets no key", () => {
	const url = "https://mapsneu.wien.gv.at/basemapvectorneu/root.json";

	assert.equal(withMaptoolkitApiKey(url, apiKey), url);
});

test("without a key in credentials every url stays as configured", () => {
	assert.equal(withMaptoolkitApiKey(style, undefined), style);
});

test("a map type without an image stays without one", () => {
	assert.equal(withMaptoolkitApiKey(undefined, apiKey), undefined);
});
