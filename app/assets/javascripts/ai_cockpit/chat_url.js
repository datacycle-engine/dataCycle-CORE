/**
 * The address Open WebUI starts a chat with: its chat page takes the question, the model and the
 * tool servers from ?q=, ?model= and a comma-separated ?tools=, and keeps them across its sign in.
 *
 * @param {{ base: string, prompt: string, modelId: string, toolIds: string[] }} chat
 * @returns {string} e.g. https://ai.example.com/?q=Hallo&model=datacycle-fast&tools=server%3Amcp%3Adatacycle
 */
export function chatUrl({ base, prompt, modelId, toolIds }) {
	const params = new URLSearchParams({ q: prompt });
	if (modelId) params.set("model", modelId);
	if (toolIds.length > 0) params.set("tools", toolIds.join(","));

	return `${base.replace(/\/+$/, "")}/?${params}`;
}
