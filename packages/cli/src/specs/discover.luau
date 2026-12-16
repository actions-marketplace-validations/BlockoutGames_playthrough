--!strict
-- Finds each level's spec files. A file belongs to a level by its name or by where it is:
--   *.unit.luau, *.integration.luau, *.e2e.luau (and .lua)   that level, in any folder of the
--                                                            project (feature-first or beside
--                                                            the code), with no setting;
--   *.spec.luau, *.test.luau (and Jest-Lua's .lua)           the level whose `specs` (a folder,
--                                                            or a glob) holds it.
-- A file two levels claim is an error naming both. Hidden folders, package installs and folders
-- with their own playthrough.toml (another project) are not searched. Results are sorted and
-- optionally kept to those whose path contains one of the command line's filters.

local fs = require("@lune/fs")
local glob = require("../util/glob")
local paths = require("../util/paths")

local discover = {}

export type SpecFile = {
	file: string, -- relative to the project: "tests/e2e/shop/Buy.e2e.luau"
	path: { string }, -- instance names below the mounted root: { "tests", "e2e", "shop", "Buy.e2e" }
	game: { string }?, -- set by the test place's build when the game itself builds the file: its instance path
}

export type Kind = "e2e" | "unit" | "integration"

-- Each level's `specs`: a folder, or a glob.
export type Roots = { unit: string, integration: string, e2e: string }

local KINDS: { Kind } = { "unit", "integration", "e2e" }
discover.KINDS = KINDS

local GENERIC = { "%.spec%.luau?$", "%.test%.luau?$" }
local SUFFIX: { [Kind]: string } =
	{ unit = "%.unit%.luau?$", integration = "%.integration%.luau?$", e2e = "%.e2e%.luau?$" }
local SKIP = { node_modules = true, Packages = true, DevPackages = true, ServerPackages = true }

local function generic(name: string): boolean
	return string.match(name, GENERIC[1]) ~= nil or string.match(name, GENERIC[2]) ~= nil
end

-- The level a file's name gives it, if any.
local function suffixed(name: string): Kind?
	for kind, pattern in SUFFIX do -- a name ends in one suffix at most, so the order doesn't matter
		if string.match(name, pattern) then
			return kind :: Kind
		end
	end
	return nil
end

-- Whether a file name is a spec's: of `kind`, or of any level.
function discover.isSpec(fileName: string, kind: Kind?): boolean
	local level = suffixed(fileName)
	return generic(fileName) or (level ~= nil and (kind == nil or level == kind))
end

-- Whether a level's `specs` holds a file.
local function holds(root: string, file: string): boolean
	if string.find(root, "[%*%?]") then
		return glob.match(root, file)
	end
	local folder = paths.normalize(root)
	return folder == "." or folder == "" or string.sub(file, 1, #folder + 1) == folder .. "/"
end

-- The levels that claim a file: its suffix's, or each whose `specs` holds a *.spec / *.test file.
-- Of two folders, one inside the other, the deeper one's level takes the file (`[unit] specs =
-- "tests"` leaves tests/integration to integration); a glob that overlaps stays a conflict.
function discover.claims(file: string, roots: Roots): { Kind }
	local name = string.match(file, "[^/]+$") or file
	local level = suffixed(name)
	if level then
		return { level :: Kind }
	end
	local claimed: { Kind } = {}
	if generic(name) then
		for _, kind in KINDS do
			if holds((roots :: any)[kind], file) then
				table.insert(claimed, kind)
			end
		end
	end
	local deepest, longest, tie = nil, -1, false
	for _, kind in claimed do
		local root = (roots :: any)[kind]
		if string.find(root, "[%*%?]") then
			return claimed
		end
		local length = #paths.normalize(root)
		if length > longest then
			deepest, longest, tie = kind, length, false
		elseif length == longest then
			tie = true
		end
	end
	return if #claimed > 1 and not tie then { deepest :: Kind } else claimed
end

-- Every file with a spec's name: in the project, and in each level's `specs` folder even when
-- that lies in another project.
function discover.files(roots: Roots): { string }
	local seen: { [string]: boolean } = {}
	local found = {}
	local function walk(directory: string, top: boolean)
		for _, name in fs.readDir(directory) do
			local full = if directory == "." then name else paths.join(directory, name)
			if fs.isDir(full) then
				if
					not SKIP[name]
					and string.sub(name, 1, 1) ~= "."
					and not (top and fs.isFile(paths.join(full, "playthrough.toml")))
				then
					walk(full, top)
				end
			elseif discover.isSpec(name) and not seen[paths.normalize(full)] then
				seen[paths.normalize(full)] = true
				table.insert(found, paths.normalize(full))
			end
		end
	end
	walk(".", true)
	for _, kind in KINDS do
		local root = (roots :: any)[kind]
		if not string.find(root, "[%*%?]") and fs.isDir(root) then
			walk(paths.normalize(root), false)
		end
	end
	table.sort(found)
	return found
end

local function keep(found: { SpecFile }, filters: { string }?): { SpecFile }
	if not filters or #filters == 0 then
		return found
	end
	local kept = {}
	for _, spec in found do
		for _, filter in filters do
			if string.find(string.lower(spec.file), string.lower(paths.normalize(filter)), 1, true) then
				table.insert(kept, spec)
				break
			end
		end
	end
	return kept
end

-- A level's spec files, sorted. `ignore` leaves out files matching one of its globs.
function discover.level(kind: Kind, roots: Roots, filters: { string }?, ignore: { string }?): { SpecFile }
	local found: { SpecFile } = {}
	for _, file in discover.files(roots) do
		local claimed = discover.claims(file, roots)
		if table.find(claimed, kind) and not (ignore and glob.any(ignore, file)) then
			if #claimed > 1 then
				local names = {}
				for _, other in claimed do
					table.insert(names, `{other} ({(roots :: any)[other]})`)
				end
				error(
					`{file} is claimed by two levels, {table.concat(names, " and ")}: move it, give it a level suffix such as .{kind}.luau, or narrow a level's specs`,
					0
				)
			end
			local segments = paths.segments(file)
			segments[#segments] = paths.instanceName(segments[#segments])
			table.insert(found, { file = file, path = segments })
		end
	end
	return keep(found, filters)
end

-- The spec files of one shard, from `--shard i/n`: every nth file starting at the ith, so each
-- folder's files spread over the machines instead of landing on one.
function discover.shard(specs: { SpecFile }, text: string): { SpecFile }
	local index, total = string.match(text, "^(%d+)/(%d+)$")
	local i, n = tonumber(index), tonumber(total)
	if i == nil or n == nil or n < 1 or i < 1 or i > n then
		error(`--shard takes i/n with 1 <= i <= n, such as 2/4; got {text}`, 0)
	end
	local kept = {}
	for position, spec in specs do
		if (position - 1) % n == i - 1 then
			table.insert(kept, spec)
		end
	end
	return kept
end

return discover
