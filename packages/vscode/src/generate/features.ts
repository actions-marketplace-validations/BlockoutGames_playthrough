// Test generation in the editor, as IntelliJ has it for JUnit: Go to Test / Create Test, a CodeLens over each exported function, and completion of whole tests in spec
// files. What generation leaves (a branch no test takes, a change no test catches) shows on its line, with a quick fix that adds a test for it to the spec. Every
// answer comes from `playthrough inspect --json` and `playthrough generate --json`.

import * as vscode from "vscode";
import * as fs from "fs";
import * as path from "path";
import { project, settings, messageOf } from "../config/settings";
import {
	VersionCache,
	insertLine,
	isSpec,
	leftMessage,
	renameAlias,
	requiredModules,
	resolveRequire,
	runJson,
	stub,
	testsLabel,
	toProjectPath,
	type Generated,
	type Left,
	type Report,
	type Survivor,
} from "./engine";

const LUAU: vscode.DocumentSelector = [
	{ language: "luau", scheme: "file" },
	{ language: "lua", scheme: "file" },
];

const isFile = (file: string) => fs.existsSync(file) && fs.statSync(file).isFile();

export function registerGenerate(): vscode.Disposable[] {
	const reports = new VersionCache<Report>();
	const generated = new VersionCache<Generated>();
	const lensesChanged = new vscode.EventEmitter<void>();
	const diagnostics = vscode.languages.createDiagnosticCollection("playthrough");
	const latest = new Map<string, Generated>(); // the last generate answer, by module

	/** What `result` leaves, each on its line of the module. */
	const showLeft = (result: Generated) => {
		latest.set(result.module, result);
		const items: (Left | Survivor)[] = [...(result.left ?? []), ...(result.survivors ?? [])];
		diagnostics.set(
			vscode.Uri.file(path.join(root(), result.module)),
			items.map((item) => {
				const line = Math.max(item.line - 1, 0);
				const severity = "likely" in item && item.likely ? vscode.DiagnosticSeverity.Hint : vscode.DiagnosticSeverity.Information;
				const diagnostic = new vscode.Diagnostic(new vscode.Range(line, 0, line, 1000), leftMessage(item), severity);
				diagnostic.source = "playthrough";
				diagnostic.code = "change" in item ? "survivor" : "left";
				return diagnostic;
			}),
		);
		return result;
	};

	const run = <T>(args: string[]) => {
		const folder = project();
		if (!folder) return Promise.reject(new Error("Open a trusted folder with playthrough.toml first."));
		const { argv, env } = settings();
		return runJson<T>(argv, args, { cwd: folder.uri.fsPath, env: { ...process.env, ...env } });
	};
	const root = () => project()?.uri.fsPath ?? "";
	const inspect = (document: vscode.TextDocument) =>
		reports.get(document.uri.fsPath, document.version, () => run<Report>(["inspect", toProjectPath(root(), document.uri.fsPath), "--json"]));
	// A dry run: what generate would write, keyed by the module and the spec asking.
	const dryRun = (module: string, key: string, version: number) =>
		generated.get(`${module}|${key}`, version, () => run<Generated>(["generate", module, "--dry-run", "--json"]).then(showLeft));
	const open = (file: string, line?: number) =>
		vscode.window.showTextDocument(vscode.Uri.file(path.join(root(), file)), {
			selection: line ? new vscode.Range(line - 1, 0, line - 1, 0) : undefined,
		});

	/** Writes the tests (of one member, or all untested) and opens the spec. */
	const generate = async (module: string, member?: string) => {
		try {
			const result = showLeft(await run<Generated>(["generate", module, "--json", ...(member ? ["--member", member] : [])]));
			if (result.problem) return void vscode.window.showWarningMessage(result.problem);
			if (!result.written) vscode.window.showInformationMessage(`Every function of ${module} is tested already.`);
			reports.clear();
			generated.clear();
			lensesChanged.fire();
			const first = member ? result.tests.find((test) => test.member === member) : result.tests[0];
			const document = await open(result.file);
			if (first) {
				const line = document.document.getText().split("\n").findIndex((text) => text.includes(`"${first.name}"`));
				if (line >= 0) document.selection = new vscode.Selection(line, 0, line, 0);
				document.revealRange(document.selection, vscode.TextEditorRevealType.InCenter);
			}
		} catch (error) {
			vscode.window.showErrorMessage(messageOf(error));
		}
	};

	const goToTest = async () => {
		const editor = vscode.window.activeTextEditor;
		if (!editor || !project()) return;
		const file = editor.document.uri.fsPath;
		const relative = toProjectPath(root(), file);
		if (isSpec(file)) {
			// From a spec, back to the modules it requires.
			const modules = requiredModules(editor.document.getText())
				.map(({ target }) => resolveRequire(file, target, isFile))
				.filter((found): found is string => !!found)
				.map((found) => toProjectPath(root(), found));
			if (modules.length === 0) return void vscode.window.showInformationMessage("This spec requires no module by path.");
			const picked = modules.length === 1 ? modules[0] : await vscode.window.showQuickPick(modules, { placeHolder: "Go to module" });
			if (picked) await open(picked);
			return;
		}
		try {
			const plan = await dryRun(relative, relative, editor.document.version);
			const specs = [...new Set([...(plan.exists ? [plan.file] : []), ...plan.specs])];
			const untested = new Set(plan.tests.map((test) => test.member)).size;
			const create = untested > 0 ? `$(add) Generate tests for ${untested} untested function${untested === 1 ? "" : "s"}` : undefined;
			if (specs.length === 1 && !create) return void (await open(specs[0]));
			if (specs.length === 0 && !create) {
				return void vscode.window.showInformationMessage(`${relative} exports no functions to test.`);
			}
			const items = [...specs.map((spec) => ({ label: spec })), ...(create ? [{ label: create, generate: true }] : [])];
			const picked = await vscode.window.showQuickPick(items, { placeHolder: specs.length ? "Go to test" : "No test yet" });
			if (!picked) return;
			if ("generate" in picked) await generate(relative);
			else await open(picked.label);
		} catch (error) {
			vscode.window.showErrorMessage(messageOf(error));
		}
	};

	const lenses: vscode.CodeLensProvider = {
		onDidChangeCodeLenses: lensesChanged.event,
		async provideCodeLenses(document) {
			// The CLI reads the file from disk, so lines are right only once it is saved.
			if (!project() || isSpec(document.uri.fsPath) || document.isDirty) return [];
			let report: Report;
			try {
				report = await inspect(document);
			} catch {
				return []; // not a module the inspector reads; nothing to show
			}
			return report.members.map((member) => {
				const range = new vscode.Range(member.line - 1, 0, member.line - 1, 0);
				if (member.tests.length === 0) {
					return new vscode.CodeLens(range, {
						title: "Generate test",
						command: "playthrough.generateTest",
						arguments: [report.module, member.name],
					});
				}
				const locations = member.tests.map(
					(test) => new vscode.Location(vscode.Uri.file(path.join(root(), test.file)), new vscode.Position(test.line - 1, 0)),
				);
				return new vscode.CodeLens(range, {
					title: testsLabel(member.tests.length),
					command: "editor.action.showReferences",
					arguments: [document.uri, range.start, locations],
				});
			});
		},
	};

	const completion: vscode.CompletionItemProvider = {
		async provideCompletionItems(document, position) {
			if (!project() || !isSpec(document.uri.fsPath)) return [];
			const word = document.getWordRangeAtPosition(position);
			const typed = word ? document.getText(word) : "";
			if (!"test".startsWith(typed.toLowerCase()) || typed.length === 0) return [];
			const items: vscode.CompletionItem[] = [];
			for (const { alias, target } of requiredModules(document.getText())) {
				const module = resolveRequire(document.uri.fsPath, target, isFile);
				if (!module) continue;
				let plan: Generated;
				try {
					plan = await dryRun(toProjectPath(root(), module), document.uri.fsPath, document.version);
				} catch {
					continue;
				}
				for (const test of plan.tests.filter((each) => each.kind === "main")) {
					const item = new vscode.CompletionItem(`test: ${test.name}`, vscode.CompletionItemKind.Snippet);
					item.filterText = `test ${test.member}`;
					item.insertText = new vscode.SnippetString(renameAlias(test.snippet, plan.alias, alias));
					item.range = word;
					item.detail = `Playthrough: ${alias}.${test.member} has no test yet`;
					item.documentation = new vscode.MarkdownString().appendCodeblock(renameAlias(test.code, plan.alias, alias), "luau");
					item.sortText = `0${test.member}`;
					items.push(item);
				}
			}
			return items;
		},
	};

	/** Adds a test for what is left to the module's spec (written first if there is none), as a snippet to fill in. */
	const addTest = async (module: string, item: Left | Survivor) => {
		try {
			let result = latest.get(module) ?? (await run<Generated>(["generate", module, "--dry-run", "--json"]));
			if (!isFile(path.join(root(), result.file))) result = showLeft(await run<Generated>(["generate", module, "--json"]));
			const editor = await open(result.file);
			const text = editor.document.getText();
			const line = insertLine(text);
			if (line < 0) return void vscode.window.showWarningMessage(`${result.file} has no end) closing Playthrough.spec to add a test before.`);
			const specFile = editor.document.uri.fsPath;
			const modulePath = path.join(root(), module);
			const alias =
				requiredModules(text).find(({ target }) => path.normalize(resolveRequire(specFile, target, isFile) ?? "") === path.normalize(modulePath))
					?.alias ?? result.alias;
			const parts = stub(item, alias, result.alias);
			const snippet = new vscode.SnippetString("\ttest(\"")
				.appendPlaceholder(parts.name)
				.appendText(`", function()\n\t\t-- ${parts.comment}\n\t\texpect(`)
				.appendPlaceholder(parts.call)
				.appendText(").toBe(")
				.appendPlaceholder("expected")
				.appendText(")\n\tend)\n\n");
			await editor.insertSnippet(snippet, new vscode.Position(line, 0));
		} catch (error) {
			vscode.window.showErrorMessage(messageOf(error));
		}
	};

	const quickFixes: vscode.CodeActionProvider = {
		provideCodeActions(document, _range, context) {
			const module = toProjectPath(root(), document.uri.fsPath);
			const result = latest.get(module);
			if (!result) return [];
			return context.diagnostics
				.filter((diagnostic) => diagnostic.source === "playthrough")
				.flatMap((diagnostic) => {
					const line = diagnostic.range.start.line + 1;
					const list: (Left | Survivor)[] = diagnostic.code === "survivor" ? (result.survivors ?? []) : (result.left ?? []);
					const item = list.find((each) => each.line === line && leftMessage(each) === diagnostic.message);
					if (!item) return [];
					const action = new vscode.CodeAction(`Add a test for this to ${result.file}`, vscode.CodeActionKind.QuickFix);
					action.diagnostics = [diagnostic];
					action.command = { title: action.title, command: "playthrough.addTest", arguments: [module, item] };
					return [action];
				});
		},
	};

	// An edited module's lines move: what was left is shown again by the next generate.
	const onChange = vscode.workspace.onDidChangeTextDocument((event) => {
		if (event.contentChanges.length > 0 && diagnostics.has(event.document.uri)) diagnostics.delete(event.document.uri);
	});

	// A saved spec can change which members are tested.
	const onSave = vscode.workspace.onDidSaveTextDocument((document) => {
		if (isSpec(document.uri.fsPath)) {
			reports.clear();
			generated.clear();
			lensesChanged.fire();
		}
	});

	return [
		lensesChanged,
		diagnostics,
		onChange,
		onSave,
		vscode.commands.registerCommand("playthrough.addTest", addTest),
		vscode.languages.registerCodeActionsProvider(LUAU, quickFixes, { providedCodeActionKinds: [vscode.CodeActionKind.QuickFix] }),
		vscode.commands.registerCommand("playthrough.goToTest", goToTest),
		vscode.commands.registerCommand("playthrough.generateTest", (module?: string, member?: string) => {
			const editor = vscode.window.activeTextEditor;
			const target = module ?? (editor && toProjectPath(root(), editor.document.uri.fsPath));
			if (target) return generate(target, member);
		}),
		vscode.languages.registerCodeLensProvider(LUAU, lenses),
		vscode.languages.registerCompletionItemProvider(LUAU, completion),
	];
}
