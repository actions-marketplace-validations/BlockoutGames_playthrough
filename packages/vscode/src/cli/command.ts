// Builds the playthrough command lines. No vscode import, so the tests run in plain Node.

import { SEPARATOR, type Kind, type Node } from "../testing/tree";

/**
 * Splits a command setting into words. Quotes group words; backslashes stay literal so that
 * Windows paths such as C:\tools\playthrough.exe work unquoted.
 */
export function splitCommand(text: string): string[] {
	const words: string[] = [];
	let word = "";
	let started = false;
	let quote: string | null = null;
	for (const char of text) {
		if (quote) {
			if (char === quote) quote = null;
			else word += char;
		} else if (char === '"' || char === "'") {
			quote = char;
			started = true;
		} else if (/\s/.test(char)) {
			if (started) words.push(word);
			word = "";
			started = false;
		} else {
			word += char;
			started = true;
		}
	}
	if (quote) throw new Error(`unclosed ${quote} in the command: ${text}`);
	if (started) words.push(word);
	return words;
}

export interface RunOptions {
	kind: Kind;
	files?: string[];
	test?: string;
	grep?: string;
	lastFailed?: boolean;
	onlyChanged?: boolean;
	coverage?: boolean;
	json: string;
}

/** The arguments of one test run, after the command's own words. */
export function runArgs(options: RunOptions): string[] {
	// `test` alone runs every level, so name the one this run is for.
	const level = { unit: ["test", "--unit"], integration: ["test", "--integration"], e2e: ["run"] }[options.kind];
	const args = [...level, ...(options.files ?? [])];
	if (options.test) args.push("--test", options.test);
	if (options.grep) args.push("--grep", options.grep);
	if (options.lastFailed) args.push("--last-failed");
	if (options.onlyChanged) args.push("--only-changed");
	if (options.coverage) args.push("--coverage");
	args.push("--json", options.json);
	return args;
}

/** How a run profile or command runs the tests. */
export interface Mode {
	coverage?: boolean;
	lastFailed?: boolean;
	/** Only the spec files changed since HEAD. */
	onlyChanged?: boolean;
	/** Only the tests whose full name contains this text. */
	grep?: string;
}

/** The arguments that run the chosen nodes of one kind. */
export function requestArgs(kind: Kind, nodes: Node[], mode: Mode, json: string): string[] {
	const single = nodes.length === 1 ? nodes[0] : undefined;
	// A group, or the last failed tests, runs every file of its kind.
	const files =
		mode.lastFailed || mode.onlyChanged || nodes.some((node) => node.kind === "group") ? [] : [...new Set(nodes.map((node) => node.file ?? ""))];
	return runArgs({
		kind,
		files,
		test: single?.kind === "test" ? single.name : undefined,
		// A block's tests are the names that start with its own.
		grep: single?.kind === "describe" ? single.name + SEPARATOR : mode.grep,
		lastFailed: mode.lastFailed,
		onlyChanged: mode.onlyChanged,
		coverage: mode.coverage,
		json,
	});
}

/**
 * The command to run: the playthrough.command setting when set, else a playthrough on PATH (where
 * Rokit, Aftman and Foreman put theirs, so a project's pin is honoured), else the extension's copy.
 */
export function chooseCommand(setting: string, onPath: boolean, managed: string | undefined): string[] | undefined {
	if (setting.trim()) return splitCommand(setting);
	if (onPath) return ["playthrough"];
	return managed ? [managed] : undefined;
}

/** The arguments of each CLI command the extension runs, after the command's own words. */
export const ARGS = {
	init: ["init"],
	initRuntime: ["init", "--runtime"],
	initAgents: ["init", "--agents"],
	doctor: ["doctor"],
	serve: ["serve"],
	survey: ["survey"],
	surveyWrite: ["survey", "--write"],
	config: ["config"],
	version: ["--version"],
	showReport: ["show-report"],
	hooksInstall: ["hooks", "install"],
	hooksUninstall: ["hooks", "uninstall"],
	mutate: (paths: string[]) => ["mutate", ...paths],
	inspect: (module: string) => ["inspect", module],
	mergeReports: (folders: string[]) => ["merge-reports", ...folders],
	mcp: ["mcp"],
} as const;
