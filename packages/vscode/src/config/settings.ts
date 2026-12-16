// The project folder and the playthrough.command and playthrough.env settings.

import * as vscode from "vscode";
import * as fs from "fs";
import * as path from "path";
import { chooseCommand } from "../cli/command";
import { resolveCommand } from "../cli/process";
import { ensureCli, managedCommand } from "../install";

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

/** The command as found now, without installing anything: undefined when there is none. */
export function findCommand(): Settings | undefined {
	const config = vscode.workspace.getConfiguration("playthrough");
	const env = config.get<Record<string, string>>("env") ?? {};
	const cwd = project()?.uri.fsPath ?? process.cwd();
	const onPath = resolveCommand("playthrough", { cwd, env: { ...process.env, ...env } }) !== undefined;
	const argv = chooseCommand(config.get<string>("command") ?? "", onPath, managedCommand());
	return argv && { argv, env };
}

/** The command and environment, installing the extension's copy of the CLI when none is found. */
export async function settings(): Promise<Settings> {
	const found = findCommand();
	if (found) return found;
	return { argv: [await ensureCli()], env: vscode.workspace.getConfiguration("playthrough").get<Record<string, string>>("env") ?? {} };
}

export const messageOf = (error: unknown) => (error instanceof Error ? error.message : String(error));
