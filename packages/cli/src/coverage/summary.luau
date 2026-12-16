--!strict
-- Which files coverage measures, and what the counters add up to: per file and in total, the
-- lines missed as ranges, the terminal table, and the threshold check.

local fs = require("@lune/fs")
local Protocol = require("../../../runtime/src/Shared/Protocol")
local paths = require("../util/paths")

local summary = {}

export type FileSummary = {
	file: string,
	lines: { number }, -- the lines that hold a statement
	hits: Protocol.Hits,
	covered: number,
	total: number,
	percent: number,
	missed: { number },
	functions: { FunctionSummary },
	functionsCovered: number,
	branches: { BranchSummary },
	branchesCovered: number,
}

export type FunctionSummary = { name: string, line: number, calls: number }
export type BranchSummary = { line: number, block: number, arm: number, taken: number }

export type Summary = {
	files: { FileSummary },
	covered: number,
	total: number,
	percent: number,
	functionsCovered: number,
	functionsTotal: number,
	branchesCovered: number,
	branchesTotal: number,
}

-- A file's functions as instrument.apply lists them: function k counts its calls at key -k.
export type Functions = { [string]: { { name: string, line: number } } }
-- A file's `if` arms as instrument.apply lists them: branch k counts at key -(#functions + k).
export type Branches = { [string]: { { line: number, block: number, arm: number } } }

-- Spec files and installed packages are never measured.
local function excluded(file: string): boolean
	return string.match(file, "%.spec%.luau?$") ~= nil
		or string.match(file, "%.test%.luau?$") ~= nil
		or string.match(file, "%.e2e%.luau?$") ~= nil
		or string.find(file, "/_Index/", 1, true) ~= nil
		or string.match(file, "^_Index/") ~= nil
end

-- Whether `file` (relative to the project) lies under one of the measured paths.
function summary.measures(file: string, include: { string }): boolean
	file = paths.normalize(file)
	if not string.match(file, "%.luau?$") or excluded(file) then
		return false
	end
	for _, path in include do
		local root = paths.normalize(path)
		if root == "." or file == root or string.sub(file, 1, #root + 1) == root .. "/" then
			return true
		end
	end
	return false
end

-- Every measured file under the include paths, sorted.
function summary.files(include: { string }): { string }
	local found = {}
	local function walk(path: string)
		if fs.isDir(path) then
			for _, name in fs.readDir(path) do
				walk(if path == "." then name else paths.join(path, name))
			end
		elseif fs.isFile(path) and summary.measures(path, include) then
			table.insert(found, paths.normalize(path))
		end
	end
	for _, path in include do
		walk(paths.normalize(path))
	end
	table.sort(found)
	return found
end

-- Adds up the hits of every instrumented file; a file no run loaded counts as not covered.
function summary.build(
	instrumented: { [string]: { number } },
	coverage: Protocol.Coverage,
	functions: Functions?,
	branches: Branches?
): Summary
	local files = {}
	local covered, total = 0, 0
	local functionsCovered, functionsTotal = 0, 0
	local branchesCovered, branchesTotal = 0, 0
	for file, lines in instrumented do
		local hits = coverage[file] or {}
		local missed = {}
		for _, line in lines do
			if (hits[line] or 0) == 0 then
				table.insert(missed, line)
			end
		end
		local called = {}
		local fileCalled = 0
		local listed: { { name: string, line: number } } = if functions then functions[file] or {} else {}
		for index, entry in listed do
			local calls = hits[-index] or 0
			table.insert(called, { name = entry.name, line = entry.line, calls = calls })
			if calls > 0 then
				fileCalled += 1
			end
		end
		functionsCovered += fileCalled
		functionsTotal += #called
		local arms = {}
		local fileTaken = 0
		local ifs: { { line: number, block: number, arm: number } } = if branches then branches[file] or {} else {}
		for index, entry in ifs do
			local taken = hits[-(#listed + index)] or 0
			table.insert(arms, { line = entry.line, block = entry.block, arm = entry.arm, taken = taken })
			if taken > 0 then
				fileTaken += 1
			end
		end
		branchesCovered += fileTaken
		branchesTotal += #arms
		local fileCovered = #lines - #missed
		table.insert(files, {
			file = file,
			lines = lines,
			hits = hits,
			covered = fileCovered,
			total = #lines,
			percent = if #lines == 0 then 100 else fileCovered / #lines * 100,
			missed = missed,
			functions = called,
			functionsCovered = fileCalled,
			branches = arms,
			branchesCovered = fileTaken,
		})
		covered += fileCovered
		total += #lines
	end
	table.sort(files, function(a, b)
		return a.file < b.file
	end)
	return {
		files = files,
		covered = covered,
		total = total,
		percent = if total == 0 then 100 else covered / total * 100,
		functionsCovered = functionsCovered,
		functionsTotal = functionsTotal,
		branchesCovered = branchesCovered,
		branchesTotal = branchesTotal,
	}
end

-- Lines as ranges: { 3, 4, 5, 9 } -> "3-5, 9". `lines` holds every statement line, so a range
-- skips the blank and comment lines between them.
function summary.ranges(missed: { number }, lines: { number }): string
	local isMissed = {}
	for _, line in missed do
		isMissed[line] = true
	end
	local parts = {}
	local first: number? = nil
	local last: number? = nil
	local function close()
		if first and last then
			table.insert(parts, if first == last then tostring(first) else `{first}-{last}`)
		end
		first, last = nil, nil
	end
	for _, line in lines do
		if isMissed[line] then
			first = first or line
			last = line
		else
			close()
		end
	end
	close()
	return table.concat(parts, ", ")
end

local function percent(value: number): string
	return string.format("%.1f%%", value)
end

-- The coverage as Markdown, for GitHub's job summary: the total, then the files below 100%,
-- worst first (at most 25).
function summary.markdown(result: Summary): string
	local functions = if result.functionsTotal > 0
		then `, {result.functionsCovered}/{result.functionsTotal} functions`
		else ""
	local branches = if result.branchesTotal > 0
		then `, {result.branchesCovered}/{result.branchesTotal} branches`
		else ""
	local lines = {
		`#### Coverage: {string.format("%.1f", result.percent)}% ({result.covered}/{result.total} lines{functions}{branches})`,
	}
	local partial = {}
	for _, file in result.files do
		if file.percent < 100 then
			table.insert(partial, file)
		end
	end
	table.sort(partial, function(a, b)
		return a.percent < b.percent
	end)
	if #partial > 0 then
		table.insert(lines, "")
		table.insert(lines, "| File | Lines | Missed |")
		table.insert(lines, "| --- | ---: | --- |")
		for index, file in partial do
			if index > 25 then
				table.insert(lines, `| … {#partial - index + 1} more | | |`)
				break
			end
			table.insert(
				lines,
				`| \`{file.file}\` | {string.format("%.1f", file.percent)}% | {summary.ranges(file.missed, file.lines)} |`
			)
		end
	end
	return table.concat(lines, "\n") .. "\n"
end

-- "3/4", right-aligned under the Functions and Branches headings.
local function ratio(covered: number, total: number): string
	return string.format("%9s", `{covered}/{total}`)
end

-- The terminal table: each file's line coverage, functions called, branches taken, and the lines
-- it missed.
function summary.table(result: Summary): string
	local width = #"All files"
	for _, file in result.files do
		width = math.max(width, #file.file)
	end
	local lines = {
		`  {"File"}{string.rep(" ", width - 4)}   Lines  Functions   Branches  Missed`,
		`  {string.rep("-", width + 52)}`,
	}
	for _, file in result.files do
		local missed = summary.ranges(file.missed, file.lines)
		if #missed > 60 then
			missed = string.sub(missed, 1, 57) .. "..."
		end
		table.insert(
			lines,
			`  {file.file}{string.rep(" ", width - #file.file)}  {string.format("%6s", percent(file.percent))}  {ratio(
				file.functionsCovered,
				#file.functions
			)}  {ratio(file.branchesCovered, #file.branches)}  {missed}`
		)
	end
	table.insert(lines, `  {string.rep("-", width + 52)}`)
	table.insert(
		lines,
		`  All files{string.rep(" ", width - 9)}  {string.format("%6s", percent(result.percent))}  {ratio(
			result.functionsCovered,
			result.functionsTotal
		)}  {ratio(result.branchesCovered, result.branchesTotal)}  {result.covered}/{result.total} lines`
	)
	return table.concat(lines, "\n")
end

return summary
