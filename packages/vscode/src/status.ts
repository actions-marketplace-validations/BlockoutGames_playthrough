// The Playthrough status bar item: the CLI's version when it is ready, "Install Playthrough" when it
// is missing, a warning after a failed doctor. A click opens a menu of the common commands.

import * as vscode from "vscode";
import { ARGS } from "./cli/command";
import { capture } from "./cli/process";
import { findCommand, messageOf, project } from "./config/settings";

const WALKTHROUGH = "blockoutgames.playthrough#start";

const MENU: (vscode.QuickPickItem & { command: string; args?: unknown[] })[] = [
	{ label: "$(run-all) Run all tests", command: "playthrough.runAll" },
	{ label: "$(git-compare) Run changed tests", command: "playthrough.runChanged" },
	{ label: "$(shield) Run tests with coverage", command: "playthrough.runWithCoverage" },
	{ label: "$(bug) Find untested logic in this file", command: "playthrough.mutateFile" },
	{ label: "$(checklist) Check setup", command: "playthrough.doctor" },
	{ label: "$(cloud-download) Install or update the command-line tool", command: "playthrough.installCli" },
	{ label: "$(file-text) Show report", command: "playthrough.showReport" },
	{ label: "$(radio-tower) Start or stop serve", command: "playthrough.toggleServe" },
	{ label: "$(settings-gear) Show resolved settings", command: "playthrough.showConfig" },
	{ label: "$(hubot) Set up the MCP server for Copilot", command: "playthrough.setupMcp" },
	{ label: "$(book) Open walkthrough", command: "workbench.action.openWalkthrough", args: [WALKTHROUGH, false] },
];

export class Status implements vscode.Disposable {
	private readonly item = vscode.window.createStatusBarItem("playthrough.status", vscode.StatusBarAlignment.Left, 1);
	private doctorFailed = false;
	private readonly subscriptions: vscode.Disposable[];

	constructor(private readonly hidden: () => boolean) {
		this.item.name = "Playthrough";
		this.item.command = "playthrough.menu";
		this.subscriptions = [
			vscode.commands.registerCommand("playthrough.menu", async () => {
				const picked = await vscode.window.showQuickPick(MENU, { placeHolder: "Playthrough" });
				if (picked) await vscode.commands.executeCommand(picked.command, ...(picked.args ?? []));
			}),
			vscode.tasks.onDidEndTaskProcess((event) => {
				const { type, command } = event.execution.task.definition;
				if (type !== "playthrough" || command !== ARGS.doctor[0]) return;
				this.doctorFailed = event.exitCode !== 0;
				void this.refresh();
			}),
			vscode.workspace.onDidChangeConfiguration((event) => event.affectsConfiguration("playthrough") && this.refresh()),
		];
	}

	async refresh() {
		if (this.hidden()) return void this.item.hide();
		const found = findCommand();
		let version: string | undefined;
		let problem: string | undefined;
		if (found) {
			try {
				const cwd = project()?.uri.fsPath ?? process.cwd();
				version = (await capture(found.argv, ARGS.version[0], { cwd, env: { ...process.env, ...found.env } })).trim().replace(/^playthrough /, "");
			} catch (error) {
				problem = messageOf(error);
			}
		}
		void vscode.commands.executeCommand("setContext", "playthrough.cliReady", version !== undefined);
		if (!found) {
			this.item.text = "$(cloud-download) Install Playthrough";
			this.item.tooltip = "Playthrough needs its command-line tool. Click for the menu.";
		} else if (problem) {
			this.item.text = "$(warning) Playthrough";
			this.item.tooltip = `The command-line tool did not start: ${problem}`;
		} else if (this.doctorFailed) {
			this.item.text = `$(warning) Playthrough ${version}`;
			this.item.tooltip = "Check setup (doctor) found a problem. Click for the menu.";
		} else {
			this.item.text = `$(beaker) Playthrough ${version}`;
			this.item.tooltip = `playthrough ${version}, run as ${found.argv.join(" ")}`;
		}
		this.item.show();
	}

	dispose() {
		this.item.dispose();
		this.subscriptions.forEach((subscription) => subscription.dispose());
	}
}
