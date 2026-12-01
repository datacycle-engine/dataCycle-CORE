// The static markup of the compliancePixie review. Model strings reach the DOM only as textContent.

export function element(
	tag,
	{ className, text, attributes = {} } = {},
	children = [],
) {
	const node = document.createElement(tag);
	if (className) node.className = className;
	if (text !== undefined) node.textContent = text;
	for (const [name, value] of Object.entries(attributes))
		node.setAttribute(name, value);
	node.append(...children);
	return node;
}

// A button in dataCycle's look with a leading icon, like the other pixies' modal buttons
// (classificationPixie, aiLector's diff): +icon+ is a Font Awesome class such as "fa-check".
export function iconButton(className, icon, text) {
	return element("button", { className, attributes: { type: "button" } }, [
		element("i", {
			className: `fa ${icon}`,
			attributes: { "aria-hidden": "true" },
		}),
		text,
	]);
}

// What the model says about one finding, below its quote: rule, explanation, evidence hint,
// suggestion and why it can only be adjusted by hand. +texts+ are the review's translations.
export function findingDetails(finding, texts) {
	const nodes = [];
	if (finding.rule)
		nodes.push(
			element("div", {
				className: "compliance-review-rule",
				text: `${texts.rule}: ${finding.rule}`,
			}),
		);
	if (finding.explanation)
		nodes.push(element("p", { text: finding.explanation }));
	if (finding.needs_evidence)
		nodes.push(
			element("div", {
				className: "compliance-review-evidence",
				text: texts.needs_evidence,
			}),
		);
	if (typeof finding.suggestion === "string")
		nodes.push(
			element("div", {
				className: "compliance-review-suggestion",
				text:
					finding.suggestion === ""
						? texts.remove
						: `${texts.suggestion}: ${finding.suggestion}`,
			}),
		);
	if (finding.placement === "manual_only")
		nodes.push(
			element("div", {
				className: "compliance-review-manual",
				text: `${texts.manual_only} ${texts[`manual_reasons.${finding.manual_reason}`] || ""}`.trim(),
			}),
		);
	return nodes;
}
