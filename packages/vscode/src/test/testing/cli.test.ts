import test from "node:test";
import assert from "node:assert/strict";
import * as fs from "fs";
import * as os from "os";
import * as path from "path";
import { requestArgs } from "../../cli/command";
import { capture, start } from "../../cli/process";
import { parseLcov } from "../../coverage/lcov";
import { coverageFolder } from "../../config/toml";
import { mapResults, missingResults } from "../../testing/results";
import { buildTree, type Node } from "../../testing/tree";

// The extension's command lines against the real CLI, from source, run as a `playthrough.command`
// of `lune run packages/cli/src/main.luau` (no `--`). Skipped without Lune.
const repo = path.resolve(__dirname, "../../../../..");
const lune = ["lune", "run", "packages/cli/src/main.luau"];
const hasLune = (process.env.PATH ?? "").split(path.delimiter).some((folder) => /rokit|lune/i.test(folder));
const spec = "fixtures/listing.spec.luau";

test("list, a run, a rerun of what failed and coverage read as the extension reads them", { skip: !hasLune && "lune is not on PATH" }, async () => {
	const folder = fs.mkdtempSync(path.join(os.tmpdir(), "playthrough-cli-"));
	const report = folder.split(path.sep).join("/");
	const config = path.join(folder, "playthrough.toml");
	const toml = `runtime = "packages/runtime/src"\n[unit]\nspecs = "fixtures"\n[report]\nfolder = ${JSON.stringify(report)}\n[coverage]\ninclude = ["packages/runtime/src/Shared/Spec"]\n`;
	fs.writeFileSync(config, toml);
	const options = { cwd: repo, env: process.env };
	const run = async (args: string[]) => start([...lune, ...args, "--config", config], options).done;
	try {
		const [group] = buildTree(JSON.parse(await capture([...lune, "--config", config], "list", options)));
		assert.equal(group.id, "group:unit");
		const file = group.children.find((node) => node.id === spec) as Node;
		assert.deepEqual(file.children.map((node) => [node.label, node.kind]), [["first", "test"], ["group", "describe"]]);

		const json = path.join(folder, "results.json");
		const { code } = await run(requestArgs("unit", [file], { coverage: true }, json));
		assert.equal(code, 0);
		const { tests } = mapResults(JSON.parse(fs.readFileSync(json, "utf8")));
		assert.deepEqual(tests.map((each) => [each.id, each.status]), [
			[`test:${spec}:first`, "passed"],
			[`test:${spec}:group › second`, "skipped"],
		]);
		const lcov = path.join(coverageFolder(toml), "lcov.info");
		assert.ok([...parseLcov(fs.readFileSync(lcov, "utf8")).keys()].some((source) => source.includes("Spec")));

		// Nothing failed, so a rerun of what failed runs nothing, exits 0 and writes no results.
		const rerun = path.join(folder, "rerun.json");
		const again = await run(requestArgs("unit", [group], { lastFailed: true }, rerun));
		assert.equal(again.code, 0);
		assert.ok(!fs.existsSync(rerun));
		assert.equal(missingResults(again.code, again.stderr), undefined);
	} finally {
		fs.rmSync(folder, { recursive: true, force: true });
	}
});

test("missingResults fails a run only when the CLI exited with an error", () => {
	assert.equal(missingResults(0, ""), undefined);
	assert.equal(missingResults(1, "  no spec files match \n"), "no spec files match");
	assert.equal(missingResults(2, ""), "playthrough exited with code 2 and wrote no results");
});
