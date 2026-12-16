// The Testing view's tree, listed by `playthrough list` and listed again when a spec or the config changes.

import * as vscode from "vscode";
import * as path from "path";
import { buildTree, groupKind, type Kind, type Node } from "./tree";
import { capture } from "../cli/process";
import { project, settings, messageOf } from "../config/settings";

const WATCHED = "**/{playthrough.toml,*.spec.luau,*.spec.lua,*.test.luau,*.test.lua,*.unit.luau,*.unit.lua,*.integration.luau,*.integration.lua,*.e2e.luau,*.e2e.lua}";

export interface Entry {
	item: vscode.TestItem;
	node: Node;
	kind: Kind;
}

// One tag per level, so the Testing view's filter can show one: @playthrough:unit.
const TAGS = { unit: new vscode.TestTag("unit"), integration: new vscode.TestTag("integration"), e2e: new vscode.TestTag("e2e") };

/** The project's own item, above unit, integration and e2e, so one click runs every level. */
export const ROOT = "project";

export class Tests implements vscode.Disposable {
	readonly controller = vscode.tests.createTestController("playthrough", "Playthrough");
	private readonly discovered = new vscode.EventEmitter<void>();
	/** Fires after each listing, when a spec or playthrough.toml changed or on a refresh. */
	readonly onDidDiscover = this.discovered.event;
	private entries = new Map<string, Entry>();
	private root: vscode.TestItem | undefined;
	private readonly watcher = vscode.workspace.createFileSystemWatcher(WATCHED);
	private timer: NodeJS.Timeout | undefined;

	constructor() {
		const refreshSoon = () => {
			clearTimeout(this.timer);
			this.timer = setTimeout(() => this.discover(), 500);
		};
		this.watcher.onDidChange(refreshSoon);
		this.watcher.onDidCreate(refreshSoon);
		this.watcher.onDidDelete(refreshSoon);
		this.controller.refreshHandler = () => this.discover();
	}

	/** The item, its node and its kind, by test item id. */
	get(id: string): Entry | undefined {
		return this.entries.get(id);
	}

	/** The current item for an id, the project's own included. */
	item(id: string): vscode.TestItem | undefined {
		return id === ROOT ? this.root : this.entries.get(id)?.item;
	}

	async discover() {
		const folder = project();
		if (!folder) return;
		const cwd = folder.uri.fsPath;
		try {
			const { argv, env } = await settings();
			const stdout = await capture(argv, "list", { cwd, env: { ...process.env, ...env } });
			const next = new Map<string, Entry>();
			const toItem = (node: Node, kind: Kind): vscode.TestItem => {
				const uri = node.file ? vscode.Uri.file(path.join(cwd, node.file)) : undefined;
				const item = this.controller.createTestItem(node.id, node.label, uri);
				if (node.line) item.range = new vscode.Range(node.line - 1, 0, node.line - 1, 0);
				if (node.error) item.error = node.error;
				if (node.skip) item.description = "skipped";
				item.tags = [TAGS[kind]];
				item.children.replace(node.children.map((child) => toItem(child, kind)));
				next.set(node.id, { item, node, kind });
				return item;
			};
			const groups = buildTree(JSON.parse(stdout));
			const root = this.controller.createTestItem(ROOT, folder.name);
			root.children.replace(groups.map((group) => toItem(group, groupKind(group.id))));
			this.controller.items.replace([root]);
			this.root = root;
			this.entries = next;
		} catch (error) {
			const item = this.controller.createTestItem("error", "Playthrough could not list the tests");
			item.error = messageOf(error);
			this.controller.items.replace([item]);
			this.root = undefined;
			this.entries = new Map();
		}
		this.discovered.fire();
	}

	dispose() {
		clearTimeout(this.timer);
		this.watcher.dispose();
		this.discovered.dispose();
		this.controller.dispose();
	}
}
