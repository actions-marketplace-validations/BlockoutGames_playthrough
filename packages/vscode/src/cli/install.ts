// The copy of the playthrough CLI the extension installs: the release zip for this platform, checked
// against the SHA-256 the extension was built with, unzipped and asked its version. No vscode import.

import * as childProcess from "child_process";
import * as crypto from "crypto";
import * as fs from "fs";
import * as path from "path";
import * as zlib from "zlib";

/** The release's name for a platform, as Rokit picks it; undefined where no build exists. */
export function targetOf(platform: string, arch: string): string | undefined {
	const os = { win32: "windows", darwin: "macos", linux: "linux" }[platform];
	const cpu = { x64: "x86_64", arm64: "aarch64" }[arch];
	return os && cpu ? `${os}-${cpu}` : undefined;
}

export const downloadUrl = (version: string, target: string) =>
	`https://github.com/BlockoutGames/playthrough/releases/download/v${version}/playthrough-${version}-${target}.zip`;

const programName = (platform: string) => (platform === "win32" ? "playthrough.exe" : "playthrough");

/** Where the copy of a version lives in the extension's storage. */
export const managedPath = (storage: string, version: string, platform: string) =>
	path.join(storage, "cli", version, programName(platform));

/** The one file in a zip: stored and deflated entries, read through the central directory. */
export function unzipSingle(zip: Buffer): { name: string; data: Buffer } {
	// The end of central directory record: its signature, searched back over the comment.
	let end = -1;
	for (let at = zip.length - 22; at >= Math.max(0, zip.length - 22 - 0xffff); at--) {
		if (zip.readUInt32LE(at) === 0x06054b50) {
			end = at;
			break;
		}
	}
	if (end < 0) throw new Error("the download is not a zip file");
	const count = zip.readUInt16LE(end + 10);
	let at = zip.readUInt32LE(end + 16);
	const files: { name: string; data: Buffer }[] = [];
	for (let index = 0; index < count; index++) {
		if (zip.readUInt32LE(at) !== 0x02014b50) throw new Error("the zip's central directory is damaged");
		const method = zip.readUInt16LE(at + 10);
		const packed = zip.readUInt32LE(at + 20);
		const size = zip.readUInt32LE(at + 24);
		const nameLength = zip.readUInt16LE(at + 28);
		const extraLength = zip.readUInt16LE(at + 30);
		const commentLength = zip.readUInt16LE(at + 32);
		const local = zip.readUInt32LE(at + 42);
		const name = zip.toString("utf8", at + 46, at + 46 + nameLength);
		at += 46 + nameLength + extraLength + commentLength;
		if (name.endsWith("/")) continue;
		if (packed === 0xffffffff || size === 0xffffffff) throw new Error("the zip is ZIP64, which this reader does not read");
		if (zip.readUInt32LE(local) !== 0x04034b50) throw new Error("the zip's entry is damaged");
		const start = local + 30 + zip.readUInt16LE(local + 26) + zip.readUInt16LE(local + 28);
		const raw = zip.subarray(start, start + packed);
		const data = method === 0 ? Buffer.from(raw) : method === 8 ? zlib.inflateRawSync(raw) : undefined;
		if (!data) throw new Error(`the zip's ${name} is packed with method ${method}, not stored or deflate`);
		if (data.length !== size) throw new Error(`the zip's ${name} has ${data.length} bytes, not ${size}`);
		files.push({ name, data });
	}
	if (files.length !== 1) throw new Error(`the zip holds ${files.length} files, not the one program`);
	return files[0];
}

export interface Checksums {
	version: string;
	sha256: Record<string, string>;
}

/** The checksums the release workflow wrote into the extension; undefined in a build without them. */
export function readChecksums(file: string): Checksums | undefined {
	if (!fs.existsSync(file)) return undefined;
	return JSON.parse(fs.readFileSync(file, "utf8")) as Checksums;
}

/** The SHA-256 the extension carries for this version and target; throws when it has none. */
function expectedHash(checksums: Checksums | undefined, version: string, target: string): string {
	if (!checksums) {
		throw new Error("This build of the extension carries no checksums, so it cannot install the command-line tool. Install it with Rokit, or set playthrough.command.");
	}
	const expected = checksums.version === version ? checksums.sha256?.[target] : undefined;
	if (!expected) throw new Error(`The extension carries no checksum for playthrough ${version} on ${target}. Install it with Rokit, or set playthrough.command.`);
	return expected.toLowerCase();
}

/** Throws unless the zip's SHA-256 is the one the extension carries for this version and target. */
export function verify(zip: Buffer, checksums: Checksums | undefined, version: string, target: string) {
	const expected = expectedHash(checksums, version, target);
	const actual = crypto.createHash("sha256").update(zip).digest("hex");
	if (actual !== expected) {
		throw new Error(`The download of playthrough ${version} does not match its checksum (got ${actual}, expected ${expected}); it was not installed. Try again; if it keeps failing, install it with Rokit.`);
	}
}

/** The version a program prints for `--version`, or an error. */
function versionOf(file: string): Promise<string> {
	return new Promise((resolve, reject) =>
		childProcess.execFile(file, ["--version"], { windowsHide: true, timeout: 30000 }, (error, stdout) =>
			error ? reject(error) : resolve(stdout.trim()),
		),
	);
}

export interface InstallOptions {
	version: string;
	storage: string;
	checksums: Checksums | undefined;
	platform?: string;
	arch?: string;
	download?: (url: string) => Promise<Buffer>;
	onProgress?: (message: string) => void;
}

async function fetchBuffer(url: string): Promise<Buffer> {
	const response = await fetch(url, { redirect: "follow" });
	if (!response.ok) throw new Error(`Downloading ${url} failed (${response.status} ${response.statusText}). Check the connection and try again, or install it with Rokit.`);
	return Buffer.from(await response.arrayBuffer());
}

/** Downloads, verifies and unzips the CLI into storage, checks its version, and removes older copies. */
export async function install(options: InstallOptions): Promise<string> {
	const platform = options.platform ?? process.platform;
	const arch = options.arch ?? process.arch;
	const { version, storage } = options;
	const target = targetOf(platform, arch);
	if (!target) throw new Error(`Playthrough has no command-line tool for ${platform} ${arch}. Build it from source and set playthrough.command.`);
	// Refused before downloading anything: an unverifiable download is never run.
	expectedHash(options.checksums, version, target);
	const url = downloadUrl(version, target);
	options.onProgress?.(`Downloading playthrough ${version}`);
	const zip = await (options.download ?? fetchBuffer)(url);
	verify(zip, options.checksums, version, target);
	const { data } = unzipSingle(zip);

	const file = managedPath(storage, version, platform);
	const folder = path.dirname(file);
	fs.mkdirSync(folder, { recursive: true });
	// Written beside it and renamed, so a half-written file is never taken for an installed one.
	const partial = `${file}.partial`;
	fs.writeFileSync(partial, data, { mode: 0o755 });
	if (platform !== "win32") fs.chmodSync(partial, 0o755);
	fs.renameSync(partial, file);

	options.onProgress?.(`Checking playthrough ${version}`);
	const found = await versionOf(file).catch((error: Error) => `an error: ${error.message}`);
	if (found !== `playthrough ${version}`) {
		fs.rmSync(folder, { recursive: true, force: true });
		throw new Error(`The installed playthrough says ${found}, not playthrough ${version}; it was removed. Try installing again, or install it with Rokit.`);
	}
	removeOlder(storage, version);
	return file;
}

/** Removes every managed version but this one. One still running (serve) stays until next time. */
export function removeOlder(storage: string, version: string) {
	const root = path.join(storage, "cli");
	if (!fs.existsSync(root)) return;
	for (const name of fs.readdirSync(root)) {
		if (name === version) continue;
		try {
			fs.rmSync(path.join(root, name), { recursive: true, force: true });
		} catch {
			// In use on Windows; removed after a later install.
		}
	}
}

/** Whether storage holds a managed copy of any version: the user chose the extension's copy once. */
export const hasAnyManaged = (storage: string) => {
	const root = path.join(storage, "cli");
	return fs.existsSync(root) && fs.readdirSync(root).length > 0;
};
