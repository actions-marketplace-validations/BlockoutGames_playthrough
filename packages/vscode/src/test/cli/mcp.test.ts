import test from "node:test";
import assert from "node:assert/strict";
import { mergeMcp } from "../../cli/mcp";

const server = { type: "stdio", command: "playthrough", args: ["mcp"] };

test("mergeMcp writes a new config with the playthrough server", () => {
	assert.deepEqual(JSON.parse(mergeMcp(undefined, "servers", ["playthrough"])), { servers: { playthrough: server } });
	assert.deepEqual(JSON.parse(mergeMcp("  ", "mcpServers", ["playthrough"])), { mcpServers: { playthrough: server } });
});

test("mergeMcp keeps every other server and key, and updates its own", () => {
	const before = JSON.stringify({
		inputs: [{ id: "token" }],
		servers: { other: { type: "stdio", command: "other" }, playthrough: { command: "old" } },
	});
	const after = JSON.parse(mergeMcp(before, "servers", ["C:\\tools\\playthrough.exe"]));
	assert.deepEqual(after.inputs, [{ id: "token" }]);
	assert.deepEqual(after.servers.other, { type: "stdio", command: "other" });
	assert.deepEqual(after.servers.playthrough, { type: "stdio", command: "C:\\tools\\playthrough.exe", args: ["mcp"] });
});

test("mergeMcp passes a command's own words before mcp", () => {
	const after = JSON.parse(mergeMcp("{}", "servers", ["lune", "run", "main.luau", "--"]));
	assert.deepEqual(after.servers.playthrough, { type: "stdio", command: "lune", args: ["run", "main.luau", "--", "mcp"] });
});

test("mergeMcp refuses a file it cannot read rather than write over it", () => {
	assert.throws(() => mergeMcp('{ // mine\n "servers": {} }', "servers", ["playthrough"]), /not plain JSON/);
	assert.throws(() => mergeMcp("[1]", "servers", ["playthrough"]), /not a JSON object/);
	assert.throws(() => mergeMcp('{ "servers": [] }', "servers", ["playthrough"]), /not an object/);
});
