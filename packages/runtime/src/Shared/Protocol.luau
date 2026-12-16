--!strict
-- The contract between the pieces of Playthrough: the names the runner gives instances in the
-- test place, the messages the server and clients exchange over the channel, and the shape of
-- a result, which the command line reads back out of Studio. Pure; the CLI requires it too.
--
-- A change to a message or a result is a change to that contract: bump `Protocol.version`, and
-- keep the CLI's reader in step (packages/cli/src/studio/boot.luau).

local Protocol = {}

-- Raised when a message or a result changes shape.
Protocol.version = 3

-- Where the runner puts things in the test place (packages/cli/src/studio/place.luau).
Protocol.FOLDER = "Playthrough" -- in ReplicatedStorage
Protocol.ROOT = "Root" -- in the folder: the specs and the runtime, at their project paths
Protocol.CHANNEL = "Channel" -- in the folder: the RemoteEvent, made by the server harness

-- Results reach the command line through Studio's log: printed as numbered chunks after this
-- marker ("PLAYTHROUGH_RESULT 1/3 {..."), each short enough that Studio does not cut the line.
Protocol.RESULT_MARKER = "PLAYTHROUGH_RESULT "
Protocol.RESULT_CHUNK = 800

-- Printed with a Unix time in milliseconds at each step of a session ("PLAYTHROUGH_TIMING server
-- 1765550000000"): the command line turns them into phase timings. They are also kept in
-- `Protocol.marks` for the result, because a multiplayer test's server prints to its own log,
-- not the one the command line reads.
Protocol.TIMING_MARKER = "PLAYTHROUGH_TIMING "
Protocol.marks = {} :: { [string]: number }

function Protocol.mark(name: string)
	local now = DateTime.now().UnixTimestampMillis
	Protocol.marks[name] = now
	print(`{Protocol.TIMING_MARKER}{name} {now}`)
end

-- Attributes on the folder the server sets for the clients.
Protocol.SHOW_CHAT = "ShowChat"
Protocol.RECORD_REMOTES = "RecordRemotes"

-- The attribute getByTestId reads. A game tags an element with SetAttribute("TestId", "shop.buy").
Protocol.TEST_ID = "TestId"

-- Client to server.
export type Ready = { kind: "ready" }
export type Log = { kind: "log", level: "error" | "warning", message: string }
export type Reply = {
	kind: "reply",
	id: number,
	ok: boolean,
	value: any,
	error: string?,
	snapshot: string?, -- the screen, when the command was refused
	screen: string?, -- the screen after a traced command
}

-- Server to client.
export type Command = { kind: "command", id: number, name: string, args: { [string]: any }, trace: boolean? }

-- One line the game printed as an error or a warning, and where.
export type LogEntry = { source: string, level: string, message: string, at: number }

export type StepTiming = { name: string, seconds: number }

export type TestStatus = "passed" | "failed" | "skipped"

-- One command of a traced test: what was asked of which client, when, and the screen after.
export type TraceEntry = {
	client: number,
	command: string,
	detail: string, -- as the test wrote it: getByText("Buy").click()
	at: number, -- seconds into the test
	seconds: number,
	ok: boolean,
	error: string?,
	screen: string?,
}

export type TestResult = {
	name: string, -- with its describe blocks: "shop › buying › takes the coins"
	status: TestStatus,
	seconds: number,
	error: string?,
	line: number?, -- the line in the spec file the failure came from
	snapshot: string?, -- the failing player's screen, as text
	steps: { StepTiming },
	logs: { LogEntry },
	flaky: boolean?, -- set by the CLI: passed only after a retry
	-- Set by the CLI with retries: what each earlier attempt did ("missing" when its file did not run).
	earlier: { { status: string, seconds: number, error: string? } }?,
	trace: { TraceEntry }?, -- a failed test's commands, when tracing
	traceDropped: number?, -- commands past Trace.MAX_ENTRIES, counted but not kept
}

export type FileResult = {
	file: string, -- relative to the project: "e2e/Shop.e2e.luau"
	tests: { TestResult },
	error: string?, -- set when the file did not run at all
	logs: { LogEntry },
	seconds: number,
	coverage: EncodedCoverage?, -- with --coverage: the hits on the server and every client
	attempts: number?, -- set by the CLI when the file ran more than once (--retries)
	kind: string?, -- set by the CLI: the level, "unit", "integration" or "end-to-end"
	-- Set by the CLI for Studio runs: seconds per phase (launch, wait, start, join, tests, teardown).
	timings: { [string]: number }?,
	marks: { [string]: number }?, -- the server's Protocol.marks, read into timings by the command line
	snapshots: { [string]: string }?, -- what the spec's snapshot file should hold for those its tests checked
	networkReset: boolean?, -- set by the boot script: it put back the network values a stopped run left
	-- A `playthrough survey` session's findings instead of tests: Roblox/Survey.luau's world and screen.
	survey: { world: any, screen: any?, screenError: string? }?,
}

-- Coverage: instrumented code counts its statements' lines in _G[COVERAGE_GLOBAL][file][line].
Protocol.COVERAGE_GLOBAL = "__PT_COV"
-- A unit run's source reader: _G[SOURCE_GLOBAL](path) is the file's text, instrumented when measured.
Protocol.SOURCE_GLOBAL = "__PT_SOURCE"
-- A unit run's Backstage factories: _G[BACKSTAGE_GLOBAL].backstage(options, Mock, Timers) and .cloud().
Protocol.BACKSTAGE_GLOBAL = "__PT_BACKSTAGE"
-- A unit run's module mocks: _G[MOCK_GLOBAL].require(path), .mock(path, value) -> undo and
-- .global(name, value) -> undo.
Protocol.MOCK_GLOBAL = "__PT_MOCK"

export type Hits = { [number]: number } -- line -> times run; -k -> calls of function k
export type Coverage = { [string]: Hits } -- file -> hits
-- As it crosses Roblox's JSON (which mangles sparse arrays): file -> "line:count,line:count".
export type EncodedCoverage = { [string]: string }

function Protocol.encodeCoverage(coverage: Coverage): EncodedCoverage
	local encoded = {}
	for file, hits in coverage do
		local parts = {}
		for line, count in hits do
			table.insert(parts, `{line}:{count}`)
		end
		encoded[file] = table.concat(parts, ",")
	end
	return encoded
end

-- Adds encoded hits into `into`, summing counts for a line seen twice.
function Protocol.mergeCoverage(into: Coverage, encoded: EncodedCoverage)
	for file, text in encoded do
		local hits = into[file] or {}
		into[file] = hits
		for line, count in string.gmatch(text, "(%-?%d+):(%d+)") do
			local number = tonumber(line) :: number
			hits[number] = (hits[number] or 0) + (tonumber(count) :: number)
		end
	end
end

-- Roblox's own scripts (CoreGui, chat, the player list) log errors in a test session, prefixed
-- "[Roblox]". They are kept in the logs, but they are not the game's.
function Protocol.isRobloxMessage(message: string): boolean
	return string.sub(message, 1, 8) == "[Roblox]"
end

return Protocol
