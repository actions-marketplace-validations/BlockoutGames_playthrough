// The Run and Run with coverage profiles: one CLI run per kind, its output streamed and its results
// mapped to the items. Run also runs continuously: again on each save, until stopped.

import * as vscode from "vscode";
import * as fs from "fs";
import * as os from "os";
import * as path from "path";
import { requestArgs, type Mode } from "../cli/command";
import { start } from "../cli/process";
import { project, settings, messageOf, type Settings } from "../config/settings";
import { readCoverage, fileCoverage, loadDetailedCoverage } from "../coverage/detail";
import type { FileCoverage } from "../coverage/lcov";
import { isSpec } from "../generate/engine";
import { coalesce } from "./continuous";
import { ROOT, type Tests } from "./controller";
import { mapResults, missingResults, type Results } from "./results";

export class Runner {
	private readonly runProfile: vscode.TestRunProfile;
	private readonly coverageProfile: vscode.TestRunProfile;

	constructor(private readonly tests: Tests) {
		const { controller } = tests;
		this.runProfile = controller.createRunProfile(
			"Run",
			vscode.TestRunProfileKind.Run,
			(request, token) => this.run(request, token, {}),
			true,
			undefined,
			true,
		);
		const coverageProfile = (this.coverageProfile = controller.createRunProfile(
			"Run with coverage",
			vscode.TestRunProfileKind.Coverage,
			(request, token) => this.run(request, token, { coverage: true }),
			true,
		));
		coverageProfile.loadDetailedCoverage = loadDetailedCoverage;
	}

	/** Runs tests for a command, with coverage or not; all of them when `include` is undefined. */
	runNow(include: vscode.TestItem[] | undefined, mode: Mode = {}) {
		const source = new vscode.CancellationTokenSource();
		const profile = mode.coverage ? this.coverageProfile : this.runProfile;
		this.run(new vscode.TestRunRequest(include, undefined, profile), source.token, mode).finally(() => source.dispose());
	}

	private async run(request: vscode.TestRunRequest, token: vscode.CancellationToken, mode: Mode) {
		if (!request.continuous) return this.runOnce(request, token, mode);
		// The tree is listed again after a save, so each run takes the chosen tests' new items.
		const fresh = (items: readonly vscode.TestItem[] | undefined) => items?.flatMap((item) => this.tests.item(item.id) ?? []);
		// shortcut: reruns every test the request chose, not only those a change touches; pick them as `playthrough test --watch` does if runs grow slow.
		const rerun = coalesce(async () => {
			if (token.isCancellationRequested) return;
			const again = new vscode.TestRunRequest(fresh(request.include), fresh(request.exclude), request.profile, true);
			await this.runOnce(again, token, mode);
		});
		let timer: NodeJS.Timeout | undefined;
		const soon = () => {
			clearTimeout(timer);
			timer = setTimeout(rerun, 300);
		};
		const subscriptions = [
			// A saved spec or playthrough.toml is listed again first; any other Luau file reruns at once.
			this.tests.onDidDiscover(soon),
			vscode.workspace.onDidSaveTextDocument((document) => {
				if (/\.luau?$/.test(document.fileName) && !isSpec(document.fileName)) soon();
			}),
		];
		await rerun();
		if (!token.isCancellationRequested) await new Promise<void>((resolve) => token.onCancellationRequested(() => resolve()));
		clearTimeout(timer);
		subscriptions.forEach((subscription) => subscription.dispose());
	}

	private async runOnce(request: vscode.TestRunRequest, token: vscode.CancellationToken, mode: Mode) {
		const folder = project();
		if (!folder) return;
		const cwd = folder.uri.fsPath;
		const { controller } = this.tests;
		const run = controller.createTestRun(request);
		// TestRun.token is newer than 1.90's types; it cancels a run a command started.
		const runToken = (run as { token?: vscode.CancellationToken }).token;
		const cancelled = () => token.isCancellationRequested || runToken?.isCancellationRequested === true;
		const output = (text: string) => run.appendOutput(text.replace(/\r?\n/g, "\r\n"));
		const excluded = new Set(request.exclude ?? []);
		const chosen: vscode.TestItem[] = [];
		// The project's item stands for its levels, which each run on their own.
		const add = (item: vscode.TestItem) => (item.id === ROOT ? item.children.forEach(add) : chosen.push(item));
		if (request.include) request.include.forEach(add);
		else controller.items.forEach(add);

		const collectLeaves = (item: vscode.TestItem, into: Map<string, vscode.TestItem>) => {
			if (excluded.has(item)) return;
			if (this.tests.get(item.id)?.node.kind === "test") into.set(item.id, item);
			item.children.forEach((child) => collectLeaves(child, into));
		};

		const coverage = new Map<string, FileCoverage>();
		// A settings error fails each kind's tests instead of the whole run.
		let config: Settings | string;
		try {
			config = await settings();
		} catch (error) {
			config = messageOf(error);
		}

		// A folder of its own, so no other user of the temp folder can stand a file in for the results.
		const folderOfResults = fs.mkdtempSync(path.join(os.tmpdir(), "playthrough-"));
		for (const kind of ["unit", "integration", "e2e"] as const) {
			const picked = chosen.filter((item) => this.tests.get(item.id)?.kind === kind);
			if (picked.length === 0 || cancelled()) continue;
			const leaves = new Map<string, vscode.TestItem>();
			picked.forEach((item) => collectLeaves(item, leaves));

			const json = path.join(folderOfResults, `${kind}.json`);
			const nodes = picked.flatMap((item) => this.tests.get(item.id)?.node ?? []);
			const args = requestArgs(kind, nodes, mode, json);
			// Which tests failed last time is known only after the run.
			if (!mode.lastFailed) leaves.forEach((item) => run.enqueued(item));

			const failAll = (text: string) => {
				const message = new vscode.TestMessage(text);
				if (leaves.size === 0) picked.forEach((item) => run.errored(item, message));
				leaves.forEach((item) => run.errored(item, message));
			};
			if (typeof config === "string") {
				failAll(config);
				continue;
			}
			const env = { ...process.env, FORCE_COLOR: "1", ...config.env };
			const child = start([...config.argv, ...args], { cwd, env, onOutput: output });
			const subscriptions = [token.onCancellationRequested(child.kill)];
			if (runToken) subscriptions.push(runToken.onCancellationRequested(child.kill));
			try {
				const { code, stderr } = await child.done;
				if (cancelled()) continue;
				if (!fs.existsSync(json)) {
					const problem = missingResults(code, stderr);
					if (problem) failAll(problem);
					else if (!mode.lastFailed) leaves.forEach((item) => run.skipped(item));
					continue;
				}
				this.report(run, mapResults(JSON.parse(fs.readFileSync(json, "utf8"))), leaves, cwd);
				if (mode.coverage) readCoverage(cwd, coverage, output);
			} catch (error) {
				failAll(messageOf(error));
			} finally {
				subscriptions.forEach((subscription) => subscription.dispose());
				fs.rmSync(json, { force: true });
			}
		}
		fs.rmSync(folderOfResults, { recursive: true, force: true });
		for (const [file, data] of coverage) {
			run.addCoverage(fileCoverage(vscode.Uri.file(path.isAbsolute(file) ? file : path.join(cwd, file)), data));
		}
		run.end();
		// The walkthrough's "Run your first test" step.
		void vscode.commands.executeCommand("setContext", "playthrough.ranTests", true);
	}

	private report(run: vscode.TestRun, results: Results, leaves: Map<string, vscode.TestItem>, cwd: string) {
		for (const outcome of results.tests) {
			// Tests outside the request ran only because they share its file.
			const item = leaves.get(outcome.id);
			if (!item) continue;
			if (outcome.status === "passed") {
				run.passed(item, outcome.duration);
				if (outcome.flaky) run.appendOutput(`Flaky: "${item.label}" passed only after a retry.\r\n`, undefined, item);
			}
			else if (outcome.status === "skipped") run.skipped(item);
			else {
				const message = new vscode.TestMessage(outcome.error ?? "failed");
				if (outcome.line) {
					const uri = vscode.Uri.file(path.join(cwd, outcome.file));
					message.location = new vscode.Location(uri, new vscode.Position(outcome.line - 1, 0));
				}
				run.failed(item, message, outcome.duration);
			}
		}
		for (const { file, error } of results.fileErrors) {
			const message = new vscode.TestMessage(error);
			const inFile = [...leaves.values()].filter((item) => this.tests.get(item.id)?.node.file === file);
			const fileItem = this.tests.get(file)?.item;
			if (inFile.length > 0) inFile.forEach((item) => run.failed(item, message));
			else if (fileItem) run.errored(fileItem, message);
		}
	}
}
