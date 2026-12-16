import test from "node:test";
import assert from "node:assert/strict";
import * as path from "path";
import {
	VersionCache,
	insertLine,
	isSpec,
	leftMessage,
	renameAlias,
	requiredModules,
	resolveRequire,
	runJson,
	stub,
	testsLabel,
	type Generated,
	type Report,
} from "../../generate/engine";

test("isSpec knows spec files by name", () => {
	for (const file of ["tests/unit/Shop.spec.luau", "a/Shop.test.lua", "src/Shop.unit.luau", "x.integration.luau", "e2e/Buy.e2e.luau"]) {
		assert.ok(isSpec(file), file);
	}
	assert.ok(!isSpec("src/shared/Shop.luau"));
	assert.ok(!isSpec("src/spec.luau"));
});

test("requiredModules lists path requires with their locals, without the runtime", () => {
	const text = [
		'local Playthrough = require("../../DevPackages/Playthrough")',
		'local fs = require("@lune/fs")',
		'local Other = require("../DevPackages/Other")',
		'local Shop = require("../../src/shared/Shop")',
		"local Cart = require('../../src/shared/Cart')",
		"local Remote = require(script.Parent.Remote)",
	].join("\n");
	assert.deepEqual(requiredModules(text), [
		{ alias: "Shop", target: "../../src/shared/Shop" },
		{ alias: "Cart", target: "../../src/shared/Cart" },
	]);
});

test("resolveRequire finds the file Luau would load", () => {
	const files = new Set([path.join("src", "shared", "Shop.luau"), path.join("src", "shared", "Cart", "init.luau")]);
	const isFile = (file: string) => files.has(path.normalize(file));
	assert.equal(resolveRequire("tests/unit/Shop.spec.luau", "../../src/shared/Shop", isFile), path.join("src", "shared", "Shop.luau"));
	assert.equal(resolveRequire("tests/unit/Cart.spec.luau", "../../src/shared/Cart", isFile), path.join("src", "shared", "Cart") + "/init.luau");
	assert.equal(resolveRequire("tests/unit/X.spec.luau", "../../src/Missing", isFile), undefined);
});

test("renameAlias names the module as the spec does, and leaves other words alone", () => {
	const snippet = 'test("add returns a number", function()\n\tlocal result = MathUtil.add(${1:1})\n\tMathUtil:reset()\n\tMyMathUtil.x()\nend)';
	assert.equal(
		renameAlias(snippet, "MathUtil", "M"),
		'test("add returns a number", function()\n\tlocal result = M.add(${1:1})\n\tM:reset()\n\tMyMathUtil.x()\nend)',
	);
	assert.equal(renameAlias(snippet, "MathUtil", "MathUtil"), snippet);
});

test("testsLabel counts tests", () => {
	assert.equal(testsLabel(1), "1 test");
	assert.equal(testsLabel(3), "3 tests");
});

test("VersionCache runs once per version and again after a failure", async () => {
	const cache = new VersionCache<number>();
	let runs = 0;
	const compute = () => Promise.resolve(++runs);
	assert.equal(await cache.get("a", 1, compute), 1);
	assert.equal(await cache.get("a", 1, compute), 1);
	assert.equal(await cache.get("a", 2, compute), 2);
	await assert.rejects(cache.get("b", 1, () => Promise.reject(new Error("no"))));
	await new Promise((resolve) => setImmediate(resolve));
	assert.equal(await cache.get("b", 1, compute), 3);
	cache.clear();
	assert.equal(await cache.get("a", 2, compute), 4);
});

// One engine: the real CLI, from source, on a module of this repository. Skipped without Lune.
const repo = path.resolve(__dirname, "../../../../..");
const lune = ["lune", "run", "packages/cli/src/main.luau", "--"];
const options = { cwd: repo, env: process.env };
const hasLune = (process.env.PATH ?? "").split(path.delimiter).some((folder) => /rokit|lune/i.test(folder));

test("inspect --json and generate --dry-run --json from the CLI", { skip: !hasLune && "lune is not on PATH" }, async () => {
	const report = await runJson<Report>(lune, ["inspect", "packages/runtime/src/Shared/Assertions/Values.luau", "--json"], options);
	assert.equal(report.name, "Values");
	const format = report.members.find((member) => member.name === "format");
	assert.ok(format && format.tests.length > 0);
	assert.deepEqual(format.params[1], { name: "depth", type: "number?", optional: true });

	const plan = await runJson<Generated>(lune, ["generate", "packages/runtime/src/Shared/Assertions/Values.luau", "--dry-run", "--json"], options);
	assert.equal(plan.file, "tests/runtime/Shared/Assertions/Values.spec.luau");
	assert.equal(plan.written, false);
	// Tests for the functions no spec tests (and for what the specs leave unrun), each as a snippet that calls it.
	const members = new Set(report.members.map((member) => member.name));
	assert.ok(plan.tests.length > 0 && plan.tests.every((generated) => members.has(generated.member)));
	assert.match(plan.tests.find((generated) => generated.member === "asymmetric")?.snippet ?? "", /Values\.asymmetric\("text", check\)/);
});

test("runJson reports the CLI's error when it prints no JSON", { skip: !hasLune && "lune is not on PATH" }, async () => {
	await assert.rejects(runJson(lune, ["inspect", "does/not/exist.luau", "--json"], options), /there is no module at does\/not\/exist\.luau/);
});

test("leftMessage says what no test does, and the closest call tried", () => {
	assert.equal(
		leftMessage({ line: 13, member: "Grade.label", condition: 'name == "x"', way: true, closest: 'Grade.label("", 1)' }),
		'No test makes `name == "x"` true. The closest call tried: Grade.label("", 1)',
	);
	assert.equal(leftMessage({ line: 4, member: "Grade.of", condition: "score < 0", way: false }), "No test makes `score < 0` false.");
	assert.equal(leftMessage({ line: 9, member: "never" }), "No test calls never.");
	assert.equal(leftMessage({ line: 7, change: "< -> <=", code: "if a < b then" }), "No test fails when < -> <= here.");
	assert.equal(
		leftMessage({ line: 9, change: "* -> /", code: "return n * 1", likely: "x * 1 is x / 1" }),
		"No test fails when * -> / here. Likely equivalent: x * 1 is x / 1.",
	);
});

test("stub starts from the closest call, with the module named as the spec names it", () => {
	assert.deepEqual(stub({ line: 13, member: "Grade.label", condition: "n > 1", way: true, closest: 'Grade.label("", 1)' }, "G", "Grade"), {
		name: "label takes the branch at line 13",
		comment: "line 13: make n > 1 true",
		call: 'G.label("", 1)',
	});
	assert.deepEqual(stub({ line: 4, member: "Grade.of", condition: "n > 1", way: false }, "Grade", "Grade"), {
		name: "of takes the branch at line 4",
		comment: "line 4: make n > 1 false",
		call: "Grade.of()",
	});
	assert.deepEqual(stub({ line: 9, member: "never" }, "Grade", "Grade"), { name: "never is called", comment: "call never", call: "never()" });
	assert.deepEqual(stub({ line: 7, change: "< -> <=", code: "if a < b then" }, "Grade", "Grade"), {
		name: "line 7 is checked",
		comment: "line 7: fail when < -> <= in if a < b then",
		call: "Grade.",
	});
});

test("insertLine finds the end) that closes the spec, or none", () => {
	assert.equal(insertLine("return Playthrough.spec(function()\r\n\ttest('a', function()\r\n\tend)\r\nend)\r\n"), 3);
	assert.equal(insertLine("return 1\n"), -1);
});
