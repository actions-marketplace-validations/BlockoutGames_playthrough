import test from "node:test";
import assert from "node:assert/strict";
import * as crypto from "crypto";
import * as fs from "fs";
import * as os from "os";
import * as path from "path";
import { downloadUrl, install, managedPath, readChecksums, removeOlder, targetOf, unzipSingle, verify } from "../../cli/install";

const fixtures = path.resolve(__dirname, "../../../src/test/fixtures");
const fixture = (name: string) => fs.readFileSync(path.join(fixtures, name));
const sha = (data: Buffer) => crypto.createHash("sha256").update(data).digest("hex");
const temp = () => fs.mkdtempSync(path.join(os.tmpdir(), "playthrough-install-"));

test("targetOf names the six release builds and nothing else", () => {
	assert.equal(targetOf("win32", "x64"), "windows-x86_64");
	assert.equal(targetOf("win32", "arm64"), "windows-aarch64");
	assert.equal(targetOf("darwin", "x64"), "macos-x86_64");
	assert.equal(targetOf("darwin", "arm64"), "macos-aarch64");
	assert.equal(targetOf("linux", "x64"), "linux-x86_64");
	assert.equal(targetOf("linux", "arm64"), "linux-aarch64");
	assert.equal(targetOf("linux", "ia32"), undefined);
	assert.equal(targetOf("freebsd", "x64"), undefined);
});

test("downloadUrl is the release's zip for the version and target", () => {
	assert.equal(
		downloadUrl("0.3.0", "linux-x86_64"),
		"https://github.com/BlockoutGames/playthrough/releases/download/v0.3.0/playthrough-0.3.0-linux-x86_64.zip",
	);
	assert.match(managedPath("/s", "0.3.0", "win32"), /cli[\\/]0\.3\.0[\\/]playthrough\.exe$/);
	assert.match(managedPath("/s", "0.3.0", "linux"), /cli[\\/]0\.3\.0[\\/]playthrough$/);
});

test("unzipSingle reads stored and deflated entries, skipping folders", () => {
	const expected = Buffer.from("#!/bin/sh\necho playthrough 9.9.9\n".repeat(20));
	const stored = unzipSingle(fixture("stored.zip"));
	assert.equal(stored.name, "playthrough");
	assert.deepEqual(stored.data, expected);
	const deflated = unzipSingle(fixture("deflate.zip"));
	assert.equal(deflated.name, "bin/playthrough.exe");
	assert.deepEqual(deflated.data, expected);
});

test("unzipSingle refuses a zip of several files and what is not a zip", () => {
	assert.throws(() => unzipSingle(fixture("two.zip")), /2 files/);
	assert.throws(() => unzipSingle(Buffer.from("not a zip at all, just some text")), /not a zip/);
});

test("verify passes a match and refuses a mismatch, another version or no checksums", () => {
	const zip = fixture("stored.zip");
	const checksums = { version: "1.0.0", sha256: { "linux-x86_64": sha(zip).toUpperCase() } };
	verify(zip, checksums, "1.0.0", "linux-x86_64");
	assert.throws(() => verify(fixture("deflate.zip"), checksums, "1.0.0", "linux-x86_64"), /does not match/);
	assert.throws(() => verify(zip, checksums, "1.0.1", "linux-x86_64"), /no checksum for playthrough 1\.0\.1/);
	assert.throws(() => verify(zip, checksums, "1.0.0", "macos-aarch64"), /no checksum/);
	assert.throws(() => verify(zip, undefined, "1.0.0", "linux-x86_64"), /carries no checksums/);
});

test("readChecksums reads the file, and is undefined in a build without one", () => {
	const folder = temp();
	assert.equal(readChecksums(path.join(folder, "checksums.json")), undefined);
	fs.writeFileSync(path.join(folder, "checksums.json"), JSON.stringify({ version: "1.0.0", sha256: { a: "b" } }));
	assert.deepEqual(readChecksums(path.join(folder, "checksums.json")), { version: "1.0.0", sha256: { a: "b" } });
});

test("install downloads nothing without checksums, and writes nothing on a mismatch", async () => {
	const storage = temp();
	let downloads = 0;
	const download = async () => (downloads++, fixture("script.zip"));
	const options = { version: "9.9.9", storage, platform: "linux", arch: "x64", download };
	await assert.rejects(install({ ...options, checksums: undefined }), /carries no checksums/);
	assert.equal(downloads, 0);
	await assert.rejects(install({ ...options, checksums: { version: "9.9.9", sha256: { "linux-x86_64": "00" } } }), /does not match/);
	assert.equal(downloads, 1);
	assert.equal(fs.existsSync(path.join(storage, "cli")), false);
});

test("install unzips, checks the version and removes older copies", { skip: process.platform === "win32" && "runs a shell script" }, async () => {
	const storage = temp();
	fs.mkdirSync(path.join(storage, "cli", "1.0.0"), { recursive: true });
	const zip = fixture("script.zip");
	let url = "";
	const file = await install({
		version: "9.9.9",
		storage,
		platform: process.platform,
		arch: "x64",
		checksums: { version: "9.9.9", sha256: { [`${targetOf(process.platform, "x64")}`]: sha(zip) } },
		download: async (from) => ((url = from), zip),
	});
	assert.match(url, /v9\.9\.9\/playthrough-9\.9\.9-\w+-x86_64\.zip$/);
	assert.equal(file, managedPath(storage, "9.9.9", process.platform));
	assert.equal(fs.statSync(file).mode & 0o777, 0o755);
	assert.deepEqual(fs.readdirSync(path.join(storage, "cli")), ["9.9.9"]);
});

test("install removes a program that does not say the version it should", { skip: process.platform === "win32" && "runs a shell script" }, async () => {
	const storage = temp();
	const zip = fixture("script.zip");
	const target = `${targetOf(process.platform, "x64")}`;
	await assert.rejects(
		install({ version: "1.2.3", storage, platform: process.platform, arch: "x64", checksums: { version: "1.2.3", sha256: { [target]: sha(zip) } }, download: async () => zip }),
		/says playthrough 9\.9\.9, not playthrough 1\.2\.3/,
	);
	assert.equal(fs.existsSync(path.join(storage, "cli", "1.2.3")), false);
});

test("removeOlder keeps only the current version", () => {
	const storage = temp();
	for (const version of ["0.1.0", "0.2.0", "0.3.0"]) fs.mkdirSync(path.join(storage, "cli", version), { recursive: true });
	removeOlder(storage, "0.3.0");
	assert.deepEqual(fs.readdirSync(path.join(storage, "cli")), ["0.3.0"]);
	removeOlder(temp(), "0.3.0");
});
