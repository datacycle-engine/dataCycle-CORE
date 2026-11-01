/**
 * Maptoolkit authenticates via the api_key query parameter. Projects set that key once, in
 * credentials, so default_map_position.yml lists maptoolkit urls without it.
 *
 * @param url [String, undefined] the url as configured
 * @param apiKey [String, undefined] the api_key from credentials
 * @return [String, undefined] the url, with the key where maptoolkit needs one
 */
export function withMaptoolkitApiKey(url, apiKey) {
	if (!apiKey || !url?.includes("maptoolkit.net")) return url;
	// Configs that still put the key into the url keep it as configured.
	if (url.includes("api_key=")) return url;

	const separator = url.includes("?") ? "&" : "?";
	return `${url}${separator}api_key=${apiKey}`;
}
