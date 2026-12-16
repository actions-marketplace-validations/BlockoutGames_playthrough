// The extension's own copy of the playthrough CLI: offered when no other is found, installed with a
// progress notification, and brought to the extension's version on the next use after an update.

import * as vscode from "vscode";
import * as fs from "fs";
import * as path from "path";
import { hasAnyManaged, install, managedPath, readChecksums } from "./cli/install";

const INSTALL_DOCS = "https://github.com/BlockoutGames/playthrough/blob/HEAD/docs/guide/installation.md";
const MISSING = "Playthrough needs its command-line tool.";

let context: vscode.ExtensionContext | undefined;
let installing: Promise<string> | undefined;
let asking: Promise<string> | undefined;
let declined = false;
const changed = new vscode.EventEmitter<void>();
/** Fires after the extension's copy is installed. */
export const onDidInstall = changed.event;

export function initInstall(extension: vscode.ExtensionContext): vscode.Disposable {
	context = extension;
	return changed;
}

const version = () => context!.extension.packageJSON.version as string;
const storage = () => context!.globalStorageUri.fsPath;

/** The extension's copy for its own version, when installed. */
export function managedCommand(): string | undefined {
	if (!context) return undefined;
	const file = managedPath(storage(), version(), process.platform);
	return fs.existsSync(file) ? file : undefined;
}

/** Installs (or updates) the extension's copy, once at a time, with a progress notification. */
export function installCli(): Promise<string> {
	if (!context) return Promise.reject(new Error("Playthrough has not started yet."));
	const checksums = path.join(context.extensionPath, "release", "checksums.json");
	installing ??= Promise.resolve(
		vscode.window.withProgress(
			{ location: vscode.ProgressLocation.Notification, title: "Playthrough" },
			async (progress) => {
				const file = await install({
					version: version(),
					storage: storage(),
					checksums: readChecksums(checksums),
					onProgress: (message) => progress.report({ message }),
				});
				changed.fire();
				return file;
			},
		),
	).finally(() => (installing = undefined));
	return installing;
}

/**
 * When no CLI is found: updates the extension's copy at once if the user chose it before (the
 * extension was updated), else asks, once a session.
 */
export function ensureCli(): Promise<string> {
	if (context && hasAnyManaged(storage())) return installCli();
	if (declined) return Promise.reject(new Error(`${MISSING} Run "Playthrough: Install or Update the Command-Line Tool".`));
	asking ??= ask().finally(() => (asking = undefined));
	return asking;
}

async function ask(): Promise<string> {
	const choice = await vscode.window.showWarningMessage(MISSING, "Install", "Use Rokit", "Settings");
	if (choice === "Install") return installCli();
	declined = true;
	if (choice === "Use Rokit") void vscode.env.openExternal(vscode.Uri.parse(INSTALL_DOCS));
	if (choice === "Settings") void vscode.commands.executeCommand("workbench.action.openSettings", "playthrough.command");
	throw new Error(MISSING);
}
