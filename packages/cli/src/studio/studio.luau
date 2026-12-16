--!strict
-- Finds Roblox Studio and runs one spec file in it: `--task RunScript` opens the test place,
-- runs the boot script and quits. On Windows Studio runs on a desktop of its own (see HELPER),
-- so neither its window nor the test clients' windows show or take focus; --headed or
-- [studio] headed shows them, as macOS always does. A run past its timeout is stopped with its
-- whole process tree (the clients are child processes), found by the test place's path in its
-- command line, so no other Studio window is touched.
--
-- The result comes back through Studio's own session log: current Studio builds accept
-- --outputFile but do not write it, while every print of the RunScript session lands in the
-- log under Roblox/logs, whose header repeats the command line (with our unique boot file).

local datetime = require("@lune/datetime")
local fs = require("@lune/fs")
local process = require("@lune/process")
local task = require("@lune/task")
local paths = require("../util/paths")

local studio = {}

-- The newest installed Studio, or `configured` / PLAYTHROUGH_STUDIO when set.
function studio.find(configured: string?): string
	local override = configured or process.env.PLAYTHROUGH_STUDIO
	if override then
		if not fs.isFile(override) then
			error(
				`Roblox Studio is not at {override}: fix --studio, [studio] path or PLAYTHROUGH_STUDIO, or unset it to find the installed one`,
				0
			)
		end
		return override
	end
	if process.os == "windows" then
		local localAppData = process.env.LOCALAPPDATA
		local versions = if localAppData then paths.join(localAppData, "Roblox", "Versions") else nil
		local best: string? = nil
		local newest = -math.huge
		if versions and fs.isDir(versions) then
			for _, name in fs.readDir(versions) do
				local candidate = paths.join(versions, name, "RobloxStudioBeta.exe")
				if fs.isFile(candidate) then
					local modified = fs.metadata(candidate).modifiedAt
					local stamp = if modified then modified.unixTimestampMillis else 0
					if stamp > newest then
						newest = stamp
						best = candidate
					end
				end
			end
		end
		if best then
			return best
		end
	elseif process.os == "macos" then
		for _, candidate in
			{
				"/Applications/RobloxStudio.app/Contents/MacOS/RobloxStudio",
				"/Applications/RobloxStudio.app/Contents/MacOS/RobloxStudioBeta",
			}
		do
			if fs.isFile(candidate) then
				return candidate
			end
		end
	else
		error("Roblox Studio runs on Windows and macOS only; run Playthrough there", 0)
	end
	error(
		"Roblox Studio was not found; install it, or set studio under [run] in playthrough.toml, or PLAYTHROUGH_STUDIO",
		0
	)
end

-- Ends every Studio process whose command line names `placeFile`, with its children.
local function stopTree(placeFile: string)
	local native = paths.native(placeFile)
	if process.os == "windows" then
		local needle = string.gsub(native, "'", "''")
		local command = "Get-CimInstance Win32_Process -Filter \"Name='RobloxStudioBeta.exe'\" | "
			.. `Where-Object \{ $_.CommandLine -like '*{needle}*' } | `
			.. "ForEach-Object { taskkill /PID $_.ProcessId /T /F | Out-Null }"
		pcall(process.exec, "powershell", { "-NoProfile", "-NonInteractive", "-Command", command })
	else
		local listed = process.exec("pgrep", { "-f", native })
		for pid in string.gmatch(listed.stdout, "%d+") do
			pcall(process.exec, "pkill", { "-TERM", "-P", pid })
			pcall(process.exec, "kill", { "-TERM", pid })
		end
	end
end

-- launchedAt and exitedAt are Unix milliseconds, for the phase timings (boot.timings).
export type Run = { timedOut: boolean, code: number, log: string, launchedAt: number, exitedAt: number }

-- Where Studio writes its session logs.
local function logFolder(): string?
	if process.os == "windows" then
		local localAppData = process.env.LOCALAPPDATA
		return if localAppData then paths.join(localAppData, "Roblox", "logs") else nil
	end
	local home = process.env.HOME
	return if home then paths.join(home, "Library", "Logs", "Roblox") else nil
end

-- The session log of the Studio launched with `bootFile`, written at or after `since`
-- (Unix seconds). Only the first lines are read to match: the header holds the command line.
function studio.sessionLog(bootFile: string, since: number): string?
	local folder = logFolder()
	if not folder or not fs.isDir(folder) then
		return nil
	end
	local needle = paths.native(bootFile)
	for _, name in fs.readDir(folder) do
		if string.find(name, "Studio", 1, true) and string.match(name, "%.log$") then
			local file = paths.join(folder, name)
			local modified = fs.metadata(file).modifiedAt
			if modified and modified.unixTimestamp >= since - 5 then
				local ok, text = pcall(fs.readFile, file)
				if ok and string.find(string.sub(text, 1, 4000), needle, 1, true) then
					return text
				end
			end
		end
	end
	return nil
end

-- A Studio started with studio.launch: `finished` turns true when it quits.
export type Launched = {
	finished: boolean,
	code: number,
	launchedAt: number,
	launched: number, -- Unix seconds, to find its session log
	placeFile: string,
	bootFile: string,
	logFile: string,
	child: any,
}

-- Every Studio this run launched and has not stopped, so a run told to end can stop them all.
local running: { [Launched]: boolean } = {}

-- Show Studio's windows (--headed or [studio] headed); the levels set it. Off Windows they
-- always show.
studio.headed = false

-- Seconds the helper may take to start Studio on its desktop before the launch shows Studio instead.
studio.HELPER_TIMEOUT = 30

-- Runs in Windows PowerShell (Lune cannot call Win32 itself). It joins a job object that ends
-- its processes when the helper ends, so Studio and the clients it starts go with the helper
-- even when the CLI is stopped; makes the desktop "Playthrough" in the user's own window
-- station (as Sysinternals Desktops does; nothing is ever shown on it); starts Studio there,
-- whose clients inherit it; prints "started"; and exits with Studio's exit code.
local HELPER = [==[
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PlaythroughDesktop {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO {
        public int cb; public string lpReserved, lpDesktop, lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }
    [StructLayout(LayoutKind.Sequential)]
    struct JOB_LIMITS {
        public long PerProcessUserTimeLimit, PerJobUserTimeLimit; public int LimitFlags;
        public UIntPtr MinimumWorkingSetSize, MaximumWorkingSetSize; public int ActiveProcessLimit;
        public UIntPtr Affinity; public int PriorityClass, SchedulingClass;
        public ulong ReadOperationCount, WriteOperationCount, OtherOperationCount, ReadTransferCount, WriteTransferCount, OtherTransferCount;
        public UIntPtr ProcessMemoryLimit, JobMemoryLimit, PeakProcessMemoryUsed, PeakJobMemoryUsed;
    }
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateDesktop(string name, IntPtr device, IntPtr mode, int flags, uint access, IntPtr attributes);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcess(string application, System.Text.StringBuilder command, IntPtr processAttributes,
        IntPtr threadAttributes, bool inherit, uint flags, IntPtr environment, string folder, ref STARTUPINFO startup,
        out PROCESS_INFORMATION information);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr CreateJobObject(IntPtr attributes, string name);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetInformationJobObject(IntPtr job, int infoClass, ref JOB_LIMITS info, int length);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);
    [DllImport("kernel32.dll")] static extern bool GetExitCodeProcess(IntPtr process, out uint code);
    static IntPtr process;
    public static void Start(string desktop, string command) {
        IntPtr job = CreateJobObject(IntPtr.Zero, null);
        JOB_LIMITS limits = new JOB_LIMITS();
        limits.LimitFlags = 0x2000 | 0x800; // kill on job close, breakaway ok
        if (job == IntPtr.Zero || !SetInformationJobObject(job, 9, ref limits, Marshal.SizeOf(limits))
            || !AssignProcessToJobObject(job, GetCurrentProcess()))
            throw new System.ComponentModel.Win32Exception();
        if (CreateDesktop(desktop, IntPtr.Zero, IntPtr.Zero, 0, 0x10000000, IntPtr.Zero) == IntPtr.Zero)
            throw new System.ComponentModel.Win32Exception();
        STARTUPINFO startup = new STARTUPINFO();
        startup.cb = Marshal.SizeOf(startup);
        startup.lpDesktop = "WinSta0\\" + desktop;
        PROCESS_INFORMATION information;
        if (!CreateProcess(null, new System.Text.StringBuilder(command), IntPtr.Zero, IntPtr.Zero, false, 0,
            IntPtr.Zero, null, ref startup, out information))
            throw new System.ComponentModel.Win32Exception();
        process = information.hProcess;
    }
    public static bool Exited(uint milliseconds) { return WaitForSingleObject(process, milliseconds) == 0; }
    public static int Code() { uint code; GetExitCodeProcess(process, out code); return (int)code; }
}
'@
[PlaythroughDesktop]::Start('Playthrough', $env:PLAYTHROUGH_DESKTOP_COMMAND)
[Console]::Out.WriteLine('started')
# Waits in steps, so Ctrl+C can still end the helper (and with it Studio).
while (-not [PlaythroughDesktop]::Exited(500)) { }
exit [PlaythroughDesktop]::Code()
]==]

-- One argument as Windows programs read it back (CommandLineToArgvW): quoted when it holds a
-- space or a quote, with the backslashes before a quote doubled.
local function quote(argument: string): string
	if argument ~= "" and not string.find(argument, '[%s"]') then
		return argument
	end
	local escaped = string.gsub(argument, '(\\*)"', function(slashes: string): string
		return slashes .. slashes .. '\\"'
	end)
	escaped = string.gsub(escaped, "(\\*)$", "%1%1")
	return `"{escaped}"`
end

-- The command line that runs `executable` with `arguments`.
function studio.commandLine(executable: string, arguments: { string }): string
	local parts = { quote(executable) }
	for _, argument in arguments do
		table.insert(parts, quote(argument))
	end
	return table.concat(parts, " ")
end

-- Whether Studio's windows show: on request, and always off Windows.
function studio.showsWindows(headed: boolean, system: string): boolean
	return headed or system ~= "windows"
end

-- Added to a timeout's message: a dialog Studio shows out of sight (a sign-in, an update) holds
-- the run up unseen.
function studio.timeoutHint(): string
	return if studio.showsWindows(studio.headed, process.os)
		then ""
		else "; Studio ran out of sight: run with --headed to see a dialog that held it up"
end

-- Starts Studio through HELPER, on its own desktop. Returns the helper, whose exit code is
-- Studio's, or nil and why it could not.
local function startHidden(executable: string, arguments: { string }): (any?, string)
	local ok, child = pcall(process.create, "powershell", {
		"-NoProfile",
		"-NonInteractive",
		"-Command",
		"iex $env:PLAYTHROUGH_DESKTOP_HELPER",
	}, {
		env = {
			PLAYTHROUGH_DESKTOP_HELPER = HELPER,
			PLAYTHROUGH_DESKTOP_COMMAND = studio.commandLine(executable, arguments),
		},
	})
	if not ok then
		return nil, string.match(tostring(child), "[^\r\n]+") or "PowerShell did not start"
	end
	local said, reading = "", true
	task.spawn(function()
		while not string.find(said, "started", 1, true) do
			local chunk = child.stdout:read()
			if not chunk then
				break
			end
			said ..= chunk
		end
		reading = false
	end)
	local deadline = os.clock() + studio.HELPER_TIMEOUT
	while reading and os.clock() < deadline do
		task.wait(0.05)
	end
	if string.find(said, "started", 1, true) then
		return child, ""
	end
	pcall(child.kill, child)
	local _, problem = pcall(child.stderr.readToEnd, child.stderr)
	local line = string.match(tostring(problem), "[^\r\n]+")
	return nil, line or `no answer in {studio.HELPER_TIMEOUT}s`
end

-- Starts Studio on `placeFile` with `bootFile`, writing its log to `logFile`, without waiting.
function studio.launch(executable: string, placeFile: string, bootFile: string, logFile: string): Launched
	local launchedAt = datetime.now().unixTimestampMillis
	local arguments = {
		"--task",
		"RunScript",
		"--localPlaceFile",
		paths.native(placeFile),
		"--runScriptFile",
		paths.native(bootFile),
		"--outputFile",
		paths.native(logFile),
		"--quitAfterExecution",
	}
	local child: any = nil
	if not studio.showsWindows(studio.headed, process.os) then
		local problem
		child, problem = startHidden(executable, arguments)
		if not child then
			studio.headed = true -- for the rest of the run: one note, not one per launch
			print(`  Studio could not start in the background ({problem}); its windows show for this run`)
		end
	end
	child = child or process.create(executable, arguments)
	local launched: Launched = {
		finished = false,
		code = 0,
		launchedAt = launchedAt,
		launched = os.time(),
		placeFile = placeFile,
		bootFile = bootFile,
		logFile = logFile,
		child = child,
	}
	running[launched] = true
	task.spawn(function()
		launched.code = child:status().code
		launched.finished = true
	end)
	return launched
end

-- Stops a launched Studio with its test clients and waits (a few seconds at most) for it to go.
-- Run on one that has quit too: a session Studio ended early can leave its clients open.
function studio.stop(launched: Launched)
	running[launched] = nil
	stopTree(launched.placeFile)
	pcall(launched.child.kill, launched.child)
	local grace = os.clock() + 10
	while not launched.finished and os.clock() < grace do
		task.wait(0.1)
	end
end

-- Reads `read` (stdin) to its end, then stops every Studio this run launched and exits 130: an
-- editor ends a run by closing its input (PLAYTHROUGH_STOP_ON_EOF), so nothing kills it from outside.
function studio.untilClosed(read: () -> string, exit: (code: number) -> ())
	repeat
		local line = read()
	until line == ""
	for launched in running do
		studio.stop(launched)
	end
	exit(130)
end

-- The log of a Studio that has quit.
function studio.log(launched: Launched): string
	local log = if fs.isFile(launched.logFile)
		then fs.readFile(launched.logFile)
		else studio.sessionLog(launched.bootFile, launched.launched)
	return log or ""
end

-- Runs Studio on `placeFile` with `bootFile`, writing its log to `logFile`. Yields until Studio
-- quits or `timeout` seconds pass.
function studio.run(executable: string, placeFile: string, bootFile: string, logFile: string, timeout: number): Run
	local launched = studio.launch(executable, placeFile, bootFile, logFile)
	local deadline = os.clock() + timeout
	while not launched.finished and os.clock() < deadline do
		task.wait(0.1)
	end
	local timedOut = not launched.finished
	if timedOut then
		studio.stop(launched)
	end
	return {
		timedOut = timedOut,
		code = launched.code,
		log = studio.log(launched),
		launchedAt = launched.launchedAt,
		exitedAt = datetime.now().unixTimestampMillis,
	}
end

return studio
