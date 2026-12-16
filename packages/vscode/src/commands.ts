// The commands package.json contributes: one for each CLI command, so no one needs the terminal.
// Test runs land in the Testing view; long commands run as tasks; quick ones answer in the
// Playthrough output channel, a message or a read-only document.

import * as vscode from "vscode";
import * as fs from "fs";
import * as path from "path";
import { ARGS, type Mode } from "./cli/command";
import { mergeMcp } from "./cli/mcp";
import { capture, start } from "./cli/process";
import { project, settings, messageOf } from "./config/settings";
import { isSpec, toProjectPath } from "./generate/engine";
import { installCli } from "./install";
import { runTask, type Serve } from "./tasks";
import type { Tests } from "./testing/controller";
import type { Runner } from "./testing/runner";
import { groupId, nodeAt, type Kind } from "./testing/tree";

const LUAU: vscode.DocumentSelector = [
	{ language: "luau", scheme: "file" },
	{ language: "lua", scheme: "file" },
];

/** The Problems source of `playthrough mutate`'s survivors, from the problem matcher in package.json. */
const MUTATE_SOURCE = "playthrough mutate";

/** Shows an error instead of throwing it from a command. */
const safely =
	<A extends unknown[]>(run: (...args: A) => unknown) =>
	async (...args: A) => {
		try {
			await run(...args);
		} catch (error) {
			vscode.window.showErrorMessage(messageOf(error));
		}
	};

const folderOrThrow = () => {
	const folder = project();
	if (!folder) throw new Error("Open a trusted folder to use Playthrough.");
	return folder;
};

/** Runs `playthrough <args>` to its end, for the quick commands. */
async function quick(args: readonly string[]) {
	const cwd = folderOrThrow().uri.fsPath;
	const { argv, env } = await settings();
	const { code, stdout, stderr } = await start([...argv, ...args], { cwd, env: { ...process.env, ...env } }).done;
	return { code, stdout, stderr, argv };
}

export function registerCommands(tests: Tests, runner: Runner, serve: Serve): vscode.Disposable[] {
	const output = vscode.window.createOutputChannel("Playthrough");

	// Read-only documents for inspect and config, by URI.
	const texts = new Map<string, string>();
	const textChanged = new vscode.EventEmitter<vscode.Uri>();
	const showText = async (name: string, text: string) => {
		const uri = vscode.Uri.from({ scheme: "playthrough", path: `/${name}` });
		texts.set(uri.toString(), text);
		textChanged.fire(uri);
		await vscode.window.showTextDocument(await vscode.workspace.openTextDocument(uri), { preview: true });
	};

	const runLevel = (kind: Kind) => {
		const item = tests.item(groupId(kind));
		if (item) runner.runNow([item]);
		else vscode.window.showInformationMessage(`There are no ${kind === "e2e" ? "end-to-end" : kind} specs yet.`);
	};
	const runAll = (mode: Mode = {}) => runner.runNow(undefined, mode);

	/** The module open in the editor, as a project path, or undefined with a message. */
	const activeModule = () => {
		const editor = vscode.window.activeTextEditor;
		const folder = project();
		if (!editor || !folder || editor.document.uri.scheme !== "file") {
			vscode.window.showInformationMessage("Open a Luau module first.");
			return undefined;
		}
		return toProjectPath(folder.uri.fsPath, editor.document.uri.fsPath);
	};

	const mutateFile = () => {
		const module = activeModule();
		if (!module) return;
		if (isSpec(module)) return void vscode.window.showInformationMessage("Open a module rather than a spec: mutate puts bugs in modules.");
		return runTask(ARGS.mutate([module]), ["$playthrough-mutate"]);
	};
	// From the Explorer's menu with its folder, else the folder of the open file.
	const mutateFolder = (uri?: vscode.Uri) => {
		const folder = project();
		const target = uri?.fsPath ?? (vscode.window.activeTextEditor && path.dirname(vscode.window.activeTextEditor.document.uri.fsPath));
		if (!folder || !target) return void vscode.window.showInformationMessage("Open a Luau module, or pick a folder in the Explorer.");
		return runTask(ARGS.mutate([toProjectPath(folder.uri.fsPath, target) || "."]), ["$playthrough-mutate"]);
	};

	const inspect = async () => {
		const module = activeModule();
		if (!module) return;
		const { code, stdout, stderr } = await quick(ARGS.inspect(module));
		if (code !== 0) throw new Error(stderr.trim() || `playthrough inspect exited with code ${code}`);
		await showText(`Inspect ${path.basename(module)}.txt`, stdout);
	};

	const showConfig = async () => {
		const { code, stdout, stderr } = await quick(ARGS.config);
		if (code !== 0) throw new Error(stderr.trim() || `playthrough config exited with code ${code}`);
		await showText("Resolved settings.toml", stdout);
	};

	const hooks = (args: readonly string[]) => async () => {
		const { code, stdout, stderr } = await quick(args);
		output.appendLine(`> playthrough ${args.join(" ")}`);
		output.append(stdout + stderr);
		output.show(true);
		if (code !== 0) throw new Error(stderr.trim() || `playthrough ${args.join(" ")} exited with code ${code}`);
	};

	const mergeReports = async () => {
		const folder = folderOrThrow();
		const picked = await vscode.window.showOpenDialog({
			canSelectFiles: false,
			canSelectFolders: true,
			canSelectMany: true,
			defaultUri: folder.uri,
			openLabel: "Merge these reports",
		});
		if (picked?.length) await runTask(ARGS.mergeReports(picked.map((uri) => toProjectPath(folder.uri.fsPath, uri.fsPath))));
	};

	const showVersion = async () => {
		const { code, stdout, stderr, argv } = await quick(ARGS.version);
		if (code !== 0) throw new Error(stderr.trim() || `playthrough --version exited with code ${code}`);
		vscode.window.showInformationMessage(`${stdout.trim()}, run as ${argv.join(" ")}`);
	};

	// Both files agents read: VS Code's own, and the shared .mcp.json the Copilot harness reads.
	const setupMcp = async () => {
		const root = folderOrThrow().uri.fsPath;
		const { argv } = await settings();
		const done: string[] = [];
		for (const [file, key] of [
			[".vscode/mcp.json", "servers"],
			[".mcp.json", "mcpServers"],
		]) {
			const full = path.join(root, file);
			try {
				const merged = mergeMcp(fs.existsSync(full) ? fs.readFileSync(full, "utf8") : undefined, key, argv);
				fs.mkdirSync(path.dirname(full), { recursive: true });
				fs.writeFileSync(full, merged);
				done.push(file);
			} catch (error) {
				vscode.window.showWarningMessage(`${file} ${messageOf(error)}.`);
			}
		}
		if (done.length) vscode.window.showInformationMessage(`The playthrough MCP server is in ${done.join(" and ")}. Start it from the file or the chat's tools.`);
	};

	const install = async () => {
		const file = await installCli();
		vscode.window.showInformationMessage(`Installed the Playthrough command-line tool: ${file}`);
	};

	// "Generate tests for this module" on each survivor mutate left in the Problems view.
	const mutateFixes: vscode.CodeActionProvider = {
		provideCodeActions(document, _range, context) {
			const survivors = context.diagnostics.filter((diagnostic) => diagnostic.source === MUTATE_SOURCE);
			const folder = project();
			if (survivors.length === 0 || !folder) return [];
			const action = new vscode.CodeAction("Generate tests for this module", vscode.CodeActionKind.QuickFix);
			action.diagnostics = survivors;
			action.command = {
				command: "playthrough.generateTest",
				title: action.title,
				arguments: [toProjectPath(folder.uri.fsPath, document.uri.fsPath)],
			};
			return [action];
		},
	};

	/** The spec file entry of the active editor. */
	const fileOfEditor = () => {
		const editor = vscode.window.activeTextEditor;
		const folder = project();
		if (!editor || !folder) return undefined;
		const file = path.relative(folder.uri.fsPath, editor.document.uri.fsPath).split(path.sep).join("/");
		const entry = tests.get(file);
		if (!entry) {
			vscode.window.showInformationMessage("This file is not a Playthrough spec. Open a spec (such as Shop.spec.luau) to run it.");
			return undefined;
		}
		return { entry, editor };
	};

	const showReport = async () => {
		const folder = project();
		if (!folder) return;
		try {
			const { argv, env } = await settings();
			await capture(argv, ARGS.showReport[0], { cwd: folder.uri.fsPath, env: { ...process.env, ...env } });
		} catch (error) {
			vscode.window.showErrorMessage(messageOf(error));
		}
	};

	return [
		vscode.commands.registerCommand("playthrough.runFile", () => {
			const found = fileOfEditor();
			if (found) runner.runNow([found.entry.item]);
		}),
		vscode.commands.registerCommand("playthrough.runAtCursor", () => {
			const found = fileOfEditor();
			if (!found) return;
			const node = nodeAt(found.entry.node, found.editor.selection.active.line + 1);
			runner.runNow([tests.get(node.id)?.item ?? found.entry.item]);
		}),
		vscode.commands.registerCommand("playthrough.rerunFailed", () => runner.runNow(undefined, { lastFailed: true })),
		vscode.commands.registerCommand("playthrough.showReport", showReport),
		vscode.commands.registerCommand("playthrough.init", () => runTask(ARGS.init)),
		vscode.commands.registerCommand("playthrough.initRuntime", () => runTask(ARGS.initRuntime)),
		vscode.commands.registerCommand("playthrough.initAgents", () => runTask(ARGS.initAgents)),
		vscode.commands.registerCommand("playthrough.doctor", () => runTask(ARGS.doctor)),
		vscode.commands.registerCommand("playthrough.installCli", safely(install)),
		vscode.commands.registerCommand("playthrough.runAll", () => runAll()),
		vscode.commands.registerCommand("playthrough.runUnit", () => runLevel("unit")),
		vscode.commands.registerCommand("playthrough.runIntegration", () => runLevel("integration")),
		vscode.commands.registerCommand("playthrough.runE2e", () => runLevel("e2e")),
		vscode.commands.registerCommand("playthrough.runMatching", async () => {
			const grep = await vscode.window.showInputBox({
				prompt: "Run the tests whose full name contains this text (a|b for either)",
				placeHolder: "shop › buys",
			});
			if (grep) runAll({ grep });
		}),
		vscode.commands.registerCommand("playthrough.runChanged", () => runAll({ onlyChanged: true })),
		vscode.commands.registerCommand("playthrough.runWithCoverage", () => runAll({ coverage: true })),
		vscode.commands.registerCommand("playthrough.mutateFile", mutateFile),
		vscode.commands.registerCommand("playthrough.mutateFolder", mutateFolder),
		vscode.commands.registerCommand("playthrough.inspect", safely(inspect)),
		vscode.commands.registerCommand("playthrough.survey", () => runTask(ARGS.survey)),
		vscode.commands.registerCommand("playthrough.surveyWrite", () => runTask(ARGS.surveyWrite)),
		vscode.commands.registerCommand("playthrough.showConfig", safely(showConfig)),
		vscode.commands.registerCommand("playthrough.hooksInstall", safely(hooks(ARGS.hooksInstall))),
		vscode.commands.registerCommand("playthrough.hooksUninstall", safely(hooks(ARGS.hooksUninstall))),
		vscode.commands.registerCommand("playthrough.mergeReports", safely(mergeReports)),
		vscode.commands.registerCommand("playthrough.setupMcp", safely(setupMcp)),
		vscode.commands.registerCommand("playthrough.version", safely(showVersion)),
		vscode.workspace.registerTextDocumentContentProvider("playthrough", {
			onDidChange: textChanged.event,
			provideTextDocumentContent: (uri) => texts.get(uri.toString()) ?? "",
		}),
		vscode.languages.registerCodeActionsProvider(LUAU, mutateFixes, { providedCodeActionKinds: [vscode.CodeActionKind.QuickFix] }),
		output,
		textChanged,
		vscode.commands.registerCommand("playthrough.startServe", () => serve.start()),
		vscode.commands.registerCommand("playthrough.stopServe", () => serve.stop()),
		vscode.commands.registerCommand("playthrough.toggleServe", () => serve.toggle()),
	];
}
