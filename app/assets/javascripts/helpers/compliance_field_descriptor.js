// Builds the compliancePixie field descriptor from an editor's form name, e.g.
//
//   thing[datahash][additional_information][0][datahash][description]
//   -> { embedded_path: [{ key: "additional_information", id: "<uuid>" }], key: "description" }
//
// The index in the form name is a position, not an identity: every embedded level is resolved
// through the hidden inputs the embedded editor renders beside it ([id] for a saved block,
// [template_name] for a new one), which +lookup+ reads for an item prefix.
const STRUCTURAL = new Set(["thing", "datahash", "translations"]);

export function formNameTokens(name) {
	const [head, ...rest] = String(name).split("[");
	return [head, ...rest.map((part) => part.replace(/\]$/, ""))];
}

export function complianceFieldDescriptor(name, lookup) {
	const tokens = formNameTokens(name);
	const path = [];
	let prefix = tokens[0];
	let leaf = [];
	let skipLocale = false;

	for (const token of tokens.slice(1)) {
		const segment = `[${token}]`;

		if (skipLocale) {
			skipLocale = false;
			prefix += segment;
			continue;
		}
		if (STRUCTURAL.has(token)) {
			skipLocale = token === "translations";
			prefix += segment;
			continue;
		}
		if (/^\d+$/.test(token)) {
			const relation = leaf.pop();
			if (!relation || leaf.length) return null;

			const item = lookup(`${prefix}${segment}[datahash]`) || {};
			if (item.id) path.push({ key: relation, id: item.id });
			else if (item.template_name)
				path.push({ key: relation, template_name: item.template_name });
			else return null;

			prefix += segment;
			leaf = [];
			continue;
		}

		leaf.push(token);
		prefix += segment;
	}

	if (!leaf.length) return null;

	return {
		embedded_path: path,
		key:
			leaf[0] +
			leaf
				.slice(1)
				.map((part) => `[${part}]`)
				.join(""),
	};
}

// Whether two descriptors name the same field: the same key under the same blocks. A new block
// (template_name, no id) never matches, since only saved fields are applied and answered.
export function sameField(a, b) {
	if (!a || !b || a.key !== b.key) return false;
	const pathA = a.embedded_path || [];
	const pathB = b.embedded_path || [];
	return (
		pathA.length === pathB.length &&
		pathA.every(
			(level, index) =>
				level.id &&
				level.key === pathB[index].key &&
				level.id === pathB[index].id,
		)
	);
}
