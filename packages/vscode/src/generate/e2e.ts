// Completion in end-to-end specs from the game's last survey: locators for its real buttons and
// text boxes, its remotes and prompts after a client handle, their names inside the string a
// method takes, and whole tests when typing `test`. Read from the CLI (`playthrough survey
// --cached --targets --json -`), again only when the survey file changes.

import * as vscode from "vscode";
import * as fs from "fs";
import * as path from "path";
import { project, settings, messageOf } from "../config/settings";
import { tomlString } from "../config/toml";
import { ARGS } from "../cli/command";
import { onDidInstall } from "../install";
import { runTask } from "../tasks";
import { runJson, toProjectPath } from "./engine";
import { clientNames, fromJson, isE2eSpec, offers, slotAt, type Targets } from "./targets";

const LUAU: vscode.DocumentSelector = [
	{ language: "luau", scheme: "file" },
	{ language: "lua", scheme: "file" },
];

const HIDE_HINT = "playthrough.hideSurveyHint";

export function registerE2e(state: vscode.Memento): vscode.Disposable[] {
	let targets: Promise<Targets> | undefined;
	let hinted = false;

	const load = () => {
		const folder = project();
		if (!folder) return Promise.reject(new Error("Open a trusted folder with playthrough.toml first."));
		targets ??= settings()
			.then(({ argv, env }) =>
				runJson<Targets>(argv, ["survey", "--cached", "--targets", "--json", "-"], { cwd: folder.uri.fsPath, env: { ...process.env, ...env } }),
			)
			.then(fromJson);
		return targets;
	};

	/** Once a session, until turned off: completion of the game's elements needs a survey. */
	const hint = async (error: unknown) => {
		if (hinted || state.get(HIDE_HINT)) return;
		hinted = true;
		const message = messageOf(error);
		const missing = /no saved survey/.test(message);
		const text = missing
			? "Playthrough completes e2e specs with the game's buttons, remotes and prompts once it has surveyed the game."
			: `Playthrough could not read the survey: ${message}`;
		const picked = await vscode.window.showInformationMessage(text, "Survey the game", "Don't show again");
		if (picked === "Survey the game") runTask(ARGS.survey);
		else if (picked === "Don't show again") await state.update(HIDE_HINT, true);
	};

	const e2eFolder = (root: string) => {
		try {
			return tomlString(fs.readFileSync(path.join(root, "playthrough.toml"), "utf8"), "run", "specs");
		} catch {
			return undefined;
		}
	};

	const completion: vscode.CompletionItemProvider = {
		async provideCompletionItems(document, position) {
			const folder = project();
			if (!folder) return [];
			const root = folder.uri.fsPath;
			if (!isE2eSpec(toProjectPath(root, document.uri.fsPath), e2eFolder(root))) return [];
			const before = document.lineAt(position.line).text.slice(0, position.character);
			const slot = slotAt(before, clientNames(document.getText()));
			if (!slot) return [];
			let found: Targets;
			try {
				found = await load();
			} catch (error) {
				void hint(error);
				return [];
			}
			const start = position.translate(0, -slot.typed.length);
			return offers(found, slot).map((offer, index) => {
				const kind = offer.snippet ? vscode.CompletionItemKind.Snippet : slot.kind === "client" ? vscode.CompletionItemKind.Method : vscode.CompletionItemKind.Value;
				const item = new vscode.CompletionItem(offer.label, kind);
				item.insertText = offer.snippet ? new vscode.SnippetString(offer.insert) : offer.insert;
				item.filterText = offer.filter;
				item.range = new vscode.Range(start, position);
				item.detail = offer.detail;
				if (offer.preview) item.documentation = new vscode.MarkdownString().appendCodeblock(offer.preview, "luau");
				item.sortText = `0${String(index).padStart(4, "0")}`;
				return item;
			});
		},
	};

	// The survey file is <report folder>/survey.json; any change to one re-reads it.
	const watcher = vscode.workspace.createFileSystemWatcher("**/survey.json");
	const forget = () => {
		targets = undefined;
		hinted = false;
	};
	return [
		watcher,
		watcher.onDidCreate(forget),
		watcher.onDidChange(forget),
		watcher.onDidDelete(forget),
		onDidInstall(forget),
		vscode.languages.registerCompletionItemProvider(LUAU, completion, ":", '"'),
	];
}
