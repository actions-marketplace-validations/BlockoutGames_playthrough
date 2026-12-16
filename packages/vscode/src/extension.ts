import * as vscode from "vscode";
import * as fs from "fs";
import * as path from "path";
import { ARGS } from "./cli/command";
import { registerCommands } from "./commands";
import { OFFER_KEY, offerSetup, type Answer } from "./config/offer";
import { project } from "./config/settings";
import { registerE2e } from "./generate/e2e";
import { registerGenerate } from "./generate/features";
import { initInstall, onDidInstall } from "./install";
import { Status } from "./status";
import { Serve, runTask } from "./tasks";
import { Tests } from "./testing/controller";
import { Runner } from "./testing/runner";

export function activate(context: vscode.ExtensionContext) {
	const folder = project()?.uri.fsPath;
	const hasConfig = () => !!folder && fs.existsSync(path.join(folder, "playthrough.toml"));
	const isRojo = !!folder && fs.readdirSync(folder).some((name) => name.endsWith(".project.json"));

	const tests = new Tests();
	const runner = new Runner(tests);
	const serve = new Serve();
	// Quiet in a workspace whose owner said never, until it has a playthrough.toml.
	const status = new Status(() => !hasConfig() && context.workspaceState.get(OFFER_KEY) === "never");
	const configured = () => vscode.commands.executeCommand("setContext", "playthrough.configured", hasConfig());
	context.subscriptions.push(
		initInstall(context),
		tests,
		serve,
		status,
		...registerCommands(tests, runner, serve),
		...registerGenerate(),
		...registerE2e(context.globalState),
		onDidInstall(() => {
			void status.refresh();
			if (hasConfig()) void tests.discover();
		}),
		tests.onDidDiscover(() => void configured()),
	);
	void configured();
	void status.refresh();
	// A project without playthrough.toml is listed once it has one: the tree's watcher sees it made.
	if (hasConfig()) void tests.discover();
	else if (isRojo) {
		void offerSetup(context.workspaceState, false, () =>
			vscode.window.showInformationMessage<NonNullable<Answer>>("Set up Playthrough tests for this project?", "Set up", "Not now", "Never for this workspace"),
		).then((setUp) => (setUp ? runTask(ARGS.init) : status.refresh()));
	}
}

export function deactivate() {}
