// The playthrough MCP server's entry in a project's MCP config. No vscode import.

/**
 * The config's text with the playthrough server under `key` ("servers" in .vscode/mcp.json,
 * "mcpServers" in .mcp.json), added or brought up to date; every other server and key kept.
 * Throws on a file that is not plain JSON (comments included) rather than write over it.
 */
export function mergeMcp(text: string | undefined, key: string, argv: string[]): string {
	let config: Record<string, unknown> = {};
	if (text?.trim()) {
		try {
			config = JSON.parse(text);
		} catch {
			throw new Error(`is not plain JSON (comments?), so it was left as it is; add the playthrough server by hand`);
		}
		if (typeof config !== "object" || config === null || Array.isArray(config)) throw new Error("is not a JSON object");
	}
	const servers = config[key] ?? {};
	if (typeof servers !== "object" || servers === null || Array.isArray(servers)) throw new Error(`has a "${key}" that is not an object`);
	const server = { type: "stdio", command: argv[0], args: [...argv.slice(1), "mcp"] };
	return JSON.stringify({ ...config, [key]: { ...servers, playthrough: server } }, null, "\t") + "\n";
}
