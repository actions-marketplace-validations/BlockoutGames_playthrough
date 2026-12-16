// The project folder and the playthrough.command and playthrough.env settings.

import * as vscode from "vscode";
import * as fs from "fs";
import * as path from "path";
import { splitCommand } from "../cli/command";

export interface Settings {
	/** The command's words, before the subcommand. */
	argv: string[];
	env: Record<string, string>;
}

/** The workspace folder with playthrough.toml, else the first one; none until it is trusted. */
export function project(): vscode.WorkspaceFolder | undefined {
	// Running specs runs the workspace's code, so nothing starts in an untrusted one.
	if (!vscode.workspace.isTrusted) return undefined;
	const folders = vscode.workspace.workspaceFolders ?? [];
	// shortcut: one project per window; multi-root workspaces use the first folder with a config.
	return folders.find((folder) => fs.existsSync(path.join(folder.uri.fsPath, "playthrough.toml"))) ?? folders[0];
}

export function settings(): Settings {
	const config = vscode.workspace.getConfiguration("playthrough");
	const argv = splitCommand(config.get<string>("command") || "playthrough");
	if (argv.length === 0) throw new Error("playthrough.command is empty");
	return { argv, env: config.get<Record<string, string>>("env") ?? {} };
}

export const messageOf = (error: unknown) => (error instanceof Error ? error.message : String(error));
