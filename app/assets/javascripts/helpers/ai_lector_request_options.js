// What an improvement's request carries besides the text (#47876/#47877), by the step its dialog is
// in: the keywords or target group of the context step, and for a refinement also the feedback and
// the answer it refines. The context goes along with every refinement, so "kürzer" after a keyword
// optimisation keeps its keywords. Kept free of the DOM so node --test can run it.
export function improvementRequestOptions(
	step,
	{ userContext, feedback, previousResponse },
) {
	switch (step) {
		case "context":
			return { user_context: userContext };
		case "finetuning":
			return {
				user_context: userContext,
				feedback,
				previous_response: previousResponse,
			};
		default:
			return {};
	}
}
