import test from "node:test";
import assert from "node:assert/strict";
import * as fs from "fs";
import * as path from "path";

// The snippets against the runtime in this repository, so a renamed API cannot leave one stale.
const repo = path.resolve(__dirname, "../../../../..");
const read = (file: string) => fs.readFileSync(path.join(repo, file), "utf8");
const snippets: Record<string, { prefix: string; description: string; body: string[] }> = JSON.parse(read("packages/vscode/snippets/luau.json"));
const runtime = read("packages/runtime/src/init.luau");
const backstage = read("packages/backstage/src/init.luau");
const matchers = read("packages/runtime/src/Shared/Assertions/Expect.luau") + read("packages/runtime/src/Client/Query/Matchers.luau");

test("every snippet has a prefix, a description and a body", () => {
	for (const [name, snippet] of Object.entries(snippets)) {
		assert.ok(snippet.prefix && snippet.description && snippet.body.length > 0, name);
	}
	const prefixes = Object.values(snippets).map((snippet) => snippet.prefix);
	assert.equal(new Set(prefixes).size, prefixes.length, "two snippets share a prefix");
});

test("every Playthrough function, stage method and matcher a snippet inserts exists", () => {
	for (const [name, { body }] of Object.entries(snippets)) {
		const text = body.join("\n");
		for (const [, api] of text.matchAll(/Playthrough\.(\w+)/g)) {
			assert.match(runtime, new RegExp(`^(function )?Playthrough\\.${api}\\b`, "m"), `${name}: Playthrough.${api}`);
		}
		for (const [, method] of text.matchAll(/\bstage:(\w+)/g)) {
			assert.match(backstage, new RegExp(`function self\\.${method}\\(`), `${name}: stage:${method}`);
		}
		for (const [, choices] of text.matchAll(/expect\([^)]*\)\.\$\{\d+\|([^|]+)\|\}/g)) {
			for (const matcher of choices.split(",")) {
				assert.match(matchers, new RegExp(`^\\t${matcher} = function`, "m"), `${name}: ${matcher}`);
			}
		}
	}
});
