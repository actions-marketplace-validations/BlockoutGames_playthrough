// Offering to set up Playthrough in a Rojo project that has no playthrough.toml: once, never nagging.
// No vscode import.

export const OFFER_KEY = "playthrough.setupOffered";

export type Answer = "Set up" | "Not now" | "Never for this workspace" | undefined;

export interface State {
	get<T>(key: string): T | undefined;
	update(key: string, value: unknown): Thenable<void> | Promise<void>;
}

/**
 * Asks once per workspace, kept in workspaceState: any answer, a dismissal included, is the last
 * time it asks. "Never" also keeps the status bar quiet there. True when the user chose Set up.
 */
export async function offerSetup(state: State, hasConfig: boolean, ask: () => Thenable<Answer> | Promise<Answer>): Promise<boolean> {
	if (hasConfig || state.get(OFFER_KEY) !== undefined) return false;
	// Recorded before asking, so a second window on the workspace does not ask as well.
	await state.update(OFFER_KEY, "asked");
	const answer = await ask();
	if (answer === "Never for this workspace") await state.update(OFFER_KEY, "never");
	return answer === "Set up";
}
