// Runs the longer CLI commands (init, doctor, serve, survey, mutate, ...) as VS Code tasks, each in
// its own terminal where it can be stopped, and shows serve in the status bar.

import * as vscode from "vscode";
import { ARGS } from "./cli/command";
import { resolveCommand, notFound } from "./cli/process";
import { project, settings, messageOf } from "./config/settings";

/** Runs `playthrough <args>` as a task; problem matchers turn its output into Problems. */
export async function runTask(args: readonly string[], problemMatchers: string[] = []): Promise<vscode.TaskExecution | undefined> {
	const folder = project();
	if (!folder) {
		vscode.window.showErrorMessage("Open a trusted folder to use Playthrough.");
		return undefined;
	}
	try {
		const { argv, env } = await settings();
		const cwd = folder.uri.fsPath;
		// Resolved here, as start() does, so a task never runs a playthrough found in the project folder.
		const file = resolveCommand(argv[0], { cwd, env: { ...process.env, ...env } });
		if (!file) throw notFound(argv[0]);
		const execution = new vscode.ProcessExecution(file, [...argv.slice(1), ...args], { cwd, env });
		const definition = { type: "playthrough", command: args[0], args: args.slice(1) };
		const task = new vscode.Task(definition, folder, args.join(" "), "playthrough", execution, problemMatchers);
		return await vscode.tasks.executeTask(task);
	} catch (error) {
		vscode.window.showErrorMessage(messageOf(error));
		return undefined;
	}
}

/** `playthrough serve` for the Studio plugin. A task, so Stop can end it. */
export class Serve implements vscode.Disposable {
	private execution: vscode.TaskExecution | undefined;
	private readonly status = vscode.window.createStatusBarItem("playthrough.serve", vscode.StatusBarAlignment.Left);
	private readonly ended = vscode.tasks.onDidEndTask((event) => {
		const { type, command } = event.execution.task.definition;
		if (type === "playthrough" && command === "serve") {
			this.execution = undefined;
			this.show();
		}
	});

	constructor() {
		// Named, so the status bar's menu can hide it.
		this.status.name = "Playthrough Serve";
		this.status.command = "playthrough.toggleServe";
		this.show();
	}

	async start() {
		if (!this.execution) this.execution = await runTask(ARGS.serve);
		this.show();
	}

	stop() {
		this.execution?.terminate();
	}

	toggle() {
		return this.execution ? this.stop() : this.start();
	}

	private show() {
		this.status.text = this.execution ? "$(radio-tower) Playthrough: serving" : "$(debug-start) Playthrough: serve";
		this.status.tooltip = this.execution ? "Stop playthrough serve" : "Start playthrough serve on localhost, for the Studio plugin";
		this.status.show();
	}

	dispose() {
		this.ended.dispose();
		this.status.dispose();
	}
}
