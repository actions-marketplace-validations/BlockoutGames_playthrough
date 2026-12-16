// Starts playthrough, and stops it by closing its input: it then ends the Studio sessions it started.

import * as childProcess from "child_process";
import * as fs from "fs";
import * as path from "path";

function isRunnable(file: string): boolean {
	try {
		if (!fs.statSync(file).isFile()) return false;
		if (process.platform !== "win32") fs.accessSync(file, fs.constants.X_OK);
		return true;
	} catch {
		return false;
	}
}

export interface ResolveOptions {
	cwd: string;
	env: NodeJS.ProcessEnv;
	platform?: NodeJS.Platform;
	isFile?: (file: string) => boolean;
}

/**
 * The absolute path of a command. A bare name is looked up on PATH only: Windows would otherwise
 * try the working folder first, so a playthrough.exe inside an opened project could run.
 */
export function resolveCommand(command: string, options: ResolveOptions): string | undefined {
	const platform = options.platform ?? process.platform;
	const paths = platform === "win32" ? path.win32 : path.posix;
	if (paths.isAbsolute(command)) return command;
	// A path the user wrote, such as tools/playthrough.exe, is theirs to choose.
	if (/[\\/]/.test(command)) return paths.resolve(options.cwd, command);
	const isFile = options.isFile ?? isRunnable;
	// Windows environment names ignore case: the key may be Path.
	const get = (name: string) => {
		const key = Object.keys(options.env).find((each) => (platform === "win32" ? each.toUpperCase() === name : each === name));
		return key ? options.env[key] : undefined;
	};
	// As Windows does: a name with an extension as it is, else each of PATHEXT's.
	const extensions =
		platform !== "win32" ? [""] : paths.extname(command) ? [""] : (get("PATHEXT") ?? ".COM;.EXE").split(";").filter(Boolean);
	const same = (a: string, b: string) =>
		platform === "win32" ? paths.resolve(a).toLowerCase() === paths.resolve(b).toLowerCase() : paths.resolve(a) === paths.resolve(b);
	for (const entry of (get("PATH") ?? "").split(paths.delimiter)) {
		const folder = entry.replace(/^"(.*)"$/, "$1");
		if (!folder || !paths.isAbsolute(folder) || same(folder, options.cwd)) continue;
		for (const extension of extensions) {
			const file = paths.join(folder, command + extension);
			if (isFile(file)) return file;
		}
	}
	return undefined;
}

export const notFound = (command: string) =>
	new Error(`Could not find "${command}". Run "Playthrough: Install or Update the Command-Line Tool", install it with Rokit, or fix playthrough.command.`);

/** How long a run told to stop has to end its Studio sessions before it is ended itself. */
export const STOP_GRACE_MS = 5000;

export interface Finished {
	code: number | null;
	stdout: string;
	stderr: string;
}

export interface Started {
	done: Promise<Finished>;
	kill: () => void;
}

/**
 * Runs argv without a shell. Rokit installs playthrough (and lune) as real executables, found
 * on PATH without one; a shell would also parse test names passed to --test, so a name with &
 * or % could break the command or run another.
 */
export function start(
	argv: string[],
	options: { cwd: string; env: NodeJS.ProcessEnv; onOutput?: (text: string) => void },
): Started {
	const file = resolveCommand(argv[0], options);
	if (!file) return { done: Promise.reject(notFound(argv[0])), kill: () => {} };
	const child = childProcess.spawn(file, argv.slice(1), {
		cwd: options.cwd,
		// Closing its input stops it: it ends the Studio sessions it started, then exits.
		env: { ...options.env, PLAYTHROUGH_STOP_ON_EOF: "1" },
		shell: false,
		windowsHide: true,
		// Its own process group on macOS and Linux, so a stuck run can be ended with all it started.
		detached: process.platform !== "win32",
	});
	let stdout = "";
	let stderr = "";
	child.stdout.setEncoding("utf8").on("data", (text: string) => {
		stdout += text;
		options.onOutput?.(text);
	});
	child.stderr.setEncoding("utf8").on("data", (text: string) => {
		stderr += text;
		options.onOutput?.(text);
	});
	const done = new Promise<Finished>((resolve, reject) => {
		child.on("error", (error: NodeJS.ErrnoException) => reject(error.code === "ENOENT" ? notFound(argv[0]) : error));
		child.on("close", (code) => resolve({ code, stdout, stderr }));
	});
	const kill = () => {
		if (child.pid === undefined || child.exitCode !== null) return;
		child.stdin.end();
		// Only if it is stuck: it and everything it started, so no hidden Studio is left behind.
		setTimeout(() => child.exitCode === null && child.signalCode === null && killTree(child), STOP_GRACE_MS).unref();
	};
	return { done, kill };
}

/** Ends a process and every process it started. */
function killTree(child: childProcess.ChildProcess) {
	const pid = child.pid;
	if (pid === undefined) return;
	if (process.platform === "win32") {
		const taskkill = path.join(process.env.SystemRoot ?? "C:\\Windows", "System32", "taskkill.exe");
		childProcess.execFile(taskkill, ["/pid", String(pid), "/t", "/f"], { windowsHide: true }, (error) => error && child.kill());
		return;
	}
	try {
		process.kill(-pid, "SIGKILL");
	} catch {
		child.kill("SIGKILL");
	}
}

/** Runs `<command> <subcommand>` to its end: its stdout, or an error with its stderr. */
export async function capture(
	command: string[],
	subcommand: string,
	options: { cwd: string; env: NodeJS.ProcessEnv },
): Promise<string> {
	const { code, stdout, stderr } = await start([...command, subcommand], options).done;
	if (code !== 0) throw new Error(stderr.trim() || `playthrough ${subcommand} exited with code ${code}`);
	return stdout;
}
