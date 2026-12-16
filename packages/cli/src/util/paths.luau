--!strict
-- Path helpers. Inside the CLI every path uses forward slashes; `native` converts one for a
-- program that wants the platform's own form (Roblox Studio on Windows).

local process = require("@lune/process")

local paths = {}

function paths.normalize(path: string): string
	local forward = string.gsub(path, "\\", "/")
	local collapsed = string.gsub(forward, "//+", "/")
	if #collapsed > 1 then
		collapsed = string.gsub(collapsed, "/$", "")
	end
	return collapsed
end

function paths.join(...: string): string
	return paths.normalize(table.concat({ ... }, "/"))
end

function paths.isAbsolute(path: string): boolean
	return string.match(path, "^%a:[/\\]") ~= nil or string.sub(path, 1, 1) == "/"
end

function paths.absolute(path: string): string
	if paths.isAbsolute(path) then
		return paths.normalize(path)
	end
	return paths.join(process.cwd, path)
end

function paths.native(path: string): string
	local absolute = paths.absolute(path)
	return if process.os == "windows" then (string.gsub(absolute, "/", "\\")) else absolute
end

-- The folders of a relative path: "tests/e2e" -> { "tests", "e2e" }.
function paths.segments(path: string): { string }
	local list = {}
	for part in string.gmatch(paths.normalize(path), "[^/]+") do
		if part ~= "." then
			table.insert(list, part)
		end
	end
	return list
end

-- The path from the folder `from` to `to`, as an href: paths.relative("a/b", "a/c.html") is
-- "../c.html". shortcut: paths on two Windows drives have no relative path; this assumes one.
function paths.relative(from: string, to: string): string
	local a, b = paths.segments(paths.absolute(from)), paths.segments(paths.absolute(to))
	local common = 0
	while common < #a and common < #b and a[common + 1] == b[common + 1] do
		common += 1
	end
	local out = {}
	for _ = common + 1, #a do
		table.insert(out, "..")
	end
	for index = common + 1, #b do
		table.insert(out, b[index])
	end
	return table.concat(out, "/")
end

-- The name Rojo gives a file's instance: the file name without .luau / .lua.
function paths.instanceName(fileName: string): string
	return (string.gsub(fileName, "%.luau?$", ""))
end

return paths
