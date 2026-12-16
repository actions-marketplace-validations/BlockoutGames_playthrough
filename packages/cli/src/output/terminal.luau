--!strict
-- The terminal report: a line per spec file as it finishes, then each failure with its spec line,
-- steps, the failing client's screen and the game's errors, then the totals. [terminal] in
-- playthrough.toml picks the style (list, dots, summary, quiet), colour, the slow mark and when
-- logs print. The other formats are beside this one (junit.luau).

local process = require("@lune/process")
local stdio = require("@lune/stdio")
local Protocol = require("../../../runtime/src/Shared/Protocol")

local report = {}

-- [terminal] settings; report.configure sets them for the run.
local settings = { reporter = "list", color = "auto", slow = 5, logs = "on-failure" }

function report.configure(terminal: { reporter: string, color: string, slow: number, logs: string })
	settings = table.clone(terminal)
end

export type LogEntry = Protocol.LogEntry
export type TestResult = Protocol.TestResult
export type FileResult = Protocol.FileResult
export type Totals = { passed: number, failed: number, skipped: number, broken: number, flaky: number }

-- Read on each call, not once, so the environment at the time of printing decides.
local function useColor(): boolean
	if settings.color ~= "auto" then
		return settings.color == "always"
	end
	return process.env.NO_COLOR == nil
		and (process.env.FORCE_COLOR ~= nil or process.env.CI == nil or process.env.GITHUB_ACTIONS ~= nil)
end

local function paint(color: string, text: string): string
	if not useColor() then
		return text
	end
	return stdio.color(color :: any) .. text .. stdio.color("reset")
end

local function dim(text: string): string
	if not useColor() then
		return text
	end
	return stdio.style("dim") .. text .. stdio.style("reset")
end

local function seconds(value: number): string
	return string.format("%.1fs", value)
end

local function indent(text: string, by: string): string
	return by .. string.gsub(text, "\n", "\n" .. by)
end

function report.totals(results: { FileResult }): Totals
	local totals = { passed = 0, failed = 0, skipped = 0, broken = 0, flaky = 0 }
	for _, file in results do
		if file.error then
			totals.broken += 1
		end
		for _, test in file.tests do
			if test.status == "passed" then
				totals.passed += 1
				if test.flaky then
					totals.flaky += 1
				end
			elseif test.status == "failed" then
				totals.failed += 1
			else
				totals.skipped += 1
			end
		end
	end
	return totals
end

local function logLines(logs: { LogEntry }?, by: string): { string }
	local lines = {}
	for _, entry in (logs or {}) :: { LogEntry } do
		table.insert(lines, dim(`{by}[{entry.level}] [{entry.source}] {entry.message}`))
	end
	return lines
end

-- What prints as a spec file finishes: a line per test (list), a character per test (dots), or
-- nothing (summary, quiet).
function report.fileLine(file: FileResult): string
	if settings.reporter == "summary" or settings.reporter == "quiet" then
		return ""
	end
	if settings.reporter == "dots" then
		local marks = { "  " }
		if file.error then
			table.insert(marks, paint("red", "✗"))
		end
		for _, test in file.tests do
			table.insert(
				marks,
				if test.flaky
					then paint("yellow", "·")
					elseif test.status == "passed" then paint("green", "·")
					elseif test.status == "failed" then paint("red", "✗")
					else paint("yellow", "-")
			)
		end
		return table.concat(marks)
	end
	local lines = {}
	if file.error then
		table.insert(lines, `  {paint("red", "✗")} {file.file} {dim("(did not run)")}`)
	end
	for _, test in file.tests do
		local mark = if test.flaky
			then paint("yellow", "✓")
			elseif test.status == "passed" then paint("green", "✓")
			elseif test.status == "failed" then paint("red", "✗")
			else paint("yellow", "-")
		local name = if test.status == "skipped" then dim(test.name) else test.name
		local note = if test.flaky then " " .. paint("yellow", "flaky") else ""
		if settings.slow > 0 and test.seconds >= settings.slow and test.status ~= "skipped" then
			note ..= " " .. paint("yellow", "slow")
		end
		table.insert(lines, `  {mark} {dim(file.file .. " ›")} {name} {dim(`({seconds(test.seconds)})`)}{note}`)
		if settings.logs == "always" then
			for _, line in logLines(test.logs, "      ") do
				table.insert(lines, line)
			end
		end
	end
	return table.concat(lines, "\n")
end

-- Prints what fileLine gives, when it gives anything.
function report.printFile(file: FileResult)
	local line = report.fileLine(file)
	if line ~= "" then
		print(line)
	end
end

-- A line before a failed spec file runs again (--retries).
function report.retryLine(file: string, attempt: number, of: number): string
	return `  {paint("yellow", "↻")} {file} {dim(`failed; running it again ({attempt} of {of})`)}`
end

local function errorsDuring(logs: { LogEntry }?): string?
	if not logs or settings.logs == "never" then
		return nil
	end
	local lines = {}
	for _, entry in logs do
		if entry.level == "error" then
			table.insert(lines, `[{entry.source}] {entry.message}`)
		end
	end
	if #lines == 0 then
		return nil
	end
	return table.concat(lines, "\n")
end

-- playthrough serve's header: its name and address, then each { label, value } aligned, then how
-- to stop it.
function report.serveHeader(address: string, rows: { { string } }): string
	local width = 0
	for _, row in rows do
		width = math.max(width, #row[1])
	end
	local out = { "", `  {paint("cyan", "Playthrough serve")} {dim("·")} {address}`, "" }
	for _, row in rows do
		table.insert(out, `  {dim(row[1] .. string.rep(" ", width - #row[1]))}  {row[2]}`)
	end
	table.insert(out, "")
	table.insert(out, dim("  Ctrl+C to stop"))
	return table.concat(out, "\n")
end

-- What serve sees of the Studio plugin, a line for each change.
local SERVE_STATUS = {
	waiting = { "○", "dim", "Waiting for the Studio plugin: open the Playthrough panel in Studio and press Connect" },
	connected = { "●", "green", "Studio connected" },
	watching = { "●", "cyan", "Studio is watching: a save runs the specs again" },
	stopped = { "○", "yellow", "Studio stopped watching (watch mode off, or the plugin closed)" },
}
function report.serveStatus(state: string): string
	local status = SERVE_STATUS[state]
	local mark = if status[2] == "dim" then dim(status[1]) else paint(status[2], status[1])
	return `\n  {mark} {status[3]}`
end

-- The files a save changed, before the plugin's watch mode runs the specs again.
function report.serveChanged(files: { string }): string
	return `\n  {paint("cyan", "↻")} {dim("changed")} {table.concat(files, ", ")}`
end

-- A run the plugin started, before its spec files' lines.
function report.serveRun(): string
	return `\n  {paint("cyan", "▶")} {dim("running in Studio")}`
end

-- The failures in full, numbered, then the totals.
function report.summary(results: { FileResult }, elapsed: number): string
	local out = {}
	local number = 0
	for _, file in (if settings.reporter == "quiet" then {} else results) :: { FileResult } do
		if file.error then
			number += 1
			table.insert(out, "")
			table.insert(out, paint("red", `  {number}) {file.file}`))
			table.insert(out, indent(file.error, "     "))
			local errors = errorsDuring(file.logs)
			if errors then
				table.insert(out, dim("     Game errors:"))
				table.insert(out, indent(errors, "       "))
			end
		end
		for _, test in file.tests do
			if test.status == "failed" then
				number += 1
				local where = if test.line then `{file.file}:{test.line}` else file.file
				table.insert(out, "")
				table.insert(out, paint("red", `  {number}) {where} › {test.name}`))
				table.insert(out, indent(test.error or "failed", "     "))
				if test.steps and #test.steps > 0 then
					local names = {}
					for _, step in test.steps do
						table.insert(names, `{step.name} ({seconds(step.seconds)})`)
					end
					table.insert(out, dim(`     Steps: {table.concat(names, " › ")}`))
				end
				if test.snapshot then
					table.insert(out, dim("     Screen:"))
					table.insert(out, dim(indent(test.snapshot, "       ")))
				end
				local errors = errorsDuring(test.logs)
				if errors then
					table.insert(out, dim("     Game errors during the test:"))
					table.insert(out, indent(errors, "       "))
				end
			end
		end
	end
	local totals = report.totals(results)
	local parts = { paint("green", `{totals.passed} passed`) }
	if totals.failed > 0 then
		table.insert(parts, paint("red", `{totals.failed} failed`))
	end
	if totals.broken > 0 then
		table.insert(
			parts,
			paint("red", `{totals.broken} spec file{if totals.broken == 1 then "" else "s"} did not run`)
		)
	end
	if totals.flaky > 0 then
		table.insert(parts, paint("yellow", `{totals.flaky} flaky`))
	end
	if totals.skipped > 0 then
		table.insert(parts, paint("yellow", `{totals.skipped} skipped`))
	end
	table.insert(out, "")
	table.insert(out, `  {table.concat(parts, ", ")} {dim(`({seconds(elapsed)})`)}`)
	return table.concat(out, "\n")
end

return report
