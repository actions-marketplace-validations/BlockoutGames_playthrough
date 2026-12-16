import test from "node:test";
import assert from "node:assert/strict";
import { start, resolveCommand, capture, STOP_GRACE_MS } from "../../cli/process";

const options = { cwd: __dirname, env: process.env };

test("output streams and the exit code comes back", async () => {
	let streamed = "";
	const child = start([process.execPath, "-e", "console.log('out'); console.error('err'); process.exit(3)"], {
		...options,
		onOutput: (text) => (streamed += text),
	});
	const { code, stdout, stderr } = await child.done;
	assert.equal(code, 3);
	assert.equal(stdout.trim(), "out");
	assert.equal(stderr.trim(), "err");
	assert.match(streamed, /out/);
});

test("a missing command says how to install it", async () => {
	await assert.rejects(start(["playthrough-not-installed-anywhere"], options).done, /Rokit/);
});

test("kill closes the input of a run, which ends itself, as playthrough does", async () => {
	const script =
		"if (process.env.PLAYTHROUGH_STOP_ON_EOF !== '1') process.exit(1); process.stdin.on('end', () => process.exit(130)); process.stdin.resume()";
	const child = start([process.execPath, "-e", script], options);
	setTimeout(child.kill, 300);
	const started = Date.now();
	assert.equal((await child.done).code, 130);
	assert.ok(Date.now() - started < STOP_GRACE_MS);
});

test("kill ends a run that ignores its closed input after the grace period", async () => {
	const child = start([process.execPath, "-e", "setTimeout(() => {}, 60000)"], options);
	setTimeout(child.kill, 300);
	const started = Date.now();
	// Ended by a signal (code null), or on Windows by taskkill (code 1).
	assert.ok([null, 1].includes((await child.done).code));
	assert.ok(Date.now() - started >= STOP_GRACE_MS);
});

test("a stuck run is ended with every process it started, as Studio sessions would be", async () => {
	const script =
		"const c = require('child_process').spawn(process.execPath, ['-e', 'setTimeout(() => {}, 60000)'], { stdio: 'ignore' });" +
		"console.log(c.pid); setTimeout(() => {}, 60000)";
	let printed = "";
	const child = start([process.execPath, "-e", script], { ...options, onOutput: (text) => (printed += text) });
	while (!/\d+\n/.test(printed)) await new Promise((resolve) => setTimeout(resolve, 50));
	const grandchild = Number(printed.trim());
	child.kill();
	await child.done;
	const alive = () => {
		try {
			process.kill(grandchild, 0);
			return true;
		} catch {
			return false;
		}
	};
	for (let tries = 0; alive() && tries < 40; tries++) await new Promise((resolve) => setTimeout(resolve, 50));
	assert.equal(alive(), false);
});

test("resolveCommand finds a bare name on PATH, never in the working folder", () => {
	const files = new Set(["c:\\project\\playthrough.exe", "c:\\tools\\playthrough.exe", "c:\\tools\\lune.cmd"]);
	// Windows file names ignore case.
	const isFile = (file: string) => files.has(file.toLowerCase());
	const env = { Path: '.;;relative\\bin;C:\\project;"C:\\tools"', PATHEXT: ".EXE;.CMD" };
	const windows = { cwd: "c:\\Project", env, platform: "win32" as const, isFile };
	assert.equal(resolveCommand("playthrough", windows), "C:\\tools\\playthrough.EXE");
	assert.equal(resolveCommand("lune", windows), "C:\\tools\\lune.CMD");
	assert.equal(resolveCommand("missing", windows), undefined);
	// A name with an extension is tried as written only.
	assert.equal(resolveCommand("playthrough.EXE", windows), "C:\\tools\\playthrough.EXE");
	assert.equal(resolveCommand("D:\\pt.exe", windows), "D:\\pt.exe");
	assert.equal(resolveCommand("tools\\pt.exe", windows), "c:\\Project\\tools\\pt.exe");
});

test("resolveCommand on other systems skips relative PATH entries", () => {
	const isFile = (file: string) => file === "/usr/bin/playthrough" || file === "/work/playthrough";
	const posix = { cwd: "/work", env: { PATH: ":.:/work:/usr/bin" }, platform: "linux" as const, isFile };
	assert.equal(resolveCommand("playthrough", posix), "/usr/bin/playthrough");
	assert.equal(resolveCommand("./playthrough", posix), "/work/playthrough");
});

test("capture gives the output, or fails with stderr or the exit code", async () => {
	const node = (script: string) => [process.execPath, "-e", script];
	assert.equal(await capture(node("process.stdout.write(process.argv[1])"), "list", options), "list");
	await assert.rejects(capture(node("console.error('bad'); process.exit(2)"), "list", options), /bad/);
	await assert.rejects(capture(node("process.exit(2)"), "show-report", options), /playthrough show-report exited with code 2/);
});
