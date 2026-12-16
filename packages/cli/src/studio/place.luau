--!strict
-- Builds the test place: the game's own Rojo (or Argon) build, plus
--   ReplicatedStorage.Playthrough.Root   the spec folder and the runtime, at the same relative
--                                        paths they have in the repository, so a spec's
--                                        require("../DevPackages/Playthrough") resolves in
--                                        Roblox exactly as it does on disk;
--   ServerScriptService.PlaythroughServer and StarterPlayerScripts.PlaythroughClient
--                                        two lines each, starting the runtime's harness.
-- The game's files are never changed: everything is written under .playthrough/work/.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local discover = require("../specs/discover")
local embedded = require("../embedded")
local paths = require("../util/paths")
local vendored = require("../util/vendored")

local place = {}

place.WORK = ".playthrough/work"

type Mount = { segments: { string }, source: string }

-- Runs the builder: Rojo or Argon, which take the same arguments for build and sourcemap.
local function exec(builder: string, arguments: { string })
	local ok, result = pcall(process.exec, builder, arguments)
	if not ok then
		error(
			`could not run {builder} ({result}); install it with Rokit and run playthrough from the project folder`,
			0
		)
	end
	if not result.ok then
		error(`{builder} {table.concat(arguments, " ")} failed:\n{result.stderr}{result.stdout}`, 0)
	end
end

-- Where the runtime comes from: the project's own Wally install when it has one (so the specs
-- and the harness share one copy), otherwise the copy built into this executable. A copy
-- `playthrough init` wrote is for the editor; the built-in copy runs in its place.
function place.runtimeMount(runtime: string): (Mount, string)
	local segments = paths.segments(runtime)
	assert(#segments >= 1, "runtime must name the module specs require, e.g. DevPackages/Playthrough")
	local onDisk = fs.isFile(runtime .. ".luau") or fs.isFile(runtime .. ".lua") or fs.isDir(runtime)
	if onDisk and not (embedded.runtime and vendored.is(runtime)) then
		local parent = table.clone(segments)
		table.remove(parent)
		if #parent == 0 then
			-- A runtime that is one file keeps its extension: Rojo's $path names the file.
			local file = if fs.isDir(runtime)
				then runtime
				elseif fs.isFile(runtime .. ".luau") then runtime .. ".luau"
				else runtime .. ".lua"
			return { segments = segments, source = file }, "project"
		end
		return { segments = parent, source = table.concat(parent, "/") }, "project"
	end
	local files = embedded.runtime
	if files == nil then
		error(`no runtime at {runtime} and none built in; run from a bundled build (lune run bundle)`, 0)
	end
	local folder = paths.join(place.WORK, "runtime", segments[#segments])
	vendored.copy(folder, files)
	return { segments = segments, source = folder }, "built-in"
end

-- A Rojo project whose root Folder holds each mount at its segments.
local function mountProject(mounts: { Mount }): string
	local tree: { [string]: any } = { ["$className"] = "Folder" }
	for _, mount in mounts do
		local node = tree
		for index, name in mount.segments do
			if index == #mount.segments then
				if node[name] ~= nil then
					error(`{table.concat(mount.segments, "/")} is mounted twice; keep specs and runtime apart`, 0)
				end
				-- Paths in a project file are relative to it; it lives in .playthrough/work/.
				node[name] = { ["$path"] = paths.relative(place.WORK, mount.source) }
			else
				node[name] = node[name] or { ["$className"] = "Folder" }
				node = node[name]
				if node["$path"] then
					error(
						`{table.concat(mount.segments, "/")} sits inside another mount; keep specs and runtime apart`,
						0
					)
				end
			end
		end
	end
	return serde.encode("json", { name = "Root", tree = tree }, true)
end

local function harness(runtime: { string }, last: string): string
	local lines = {
		"-- Added by Playthrough to the test build only.",
		'local folder = game:GetService("ReplicatedStorage"):WaitForChild("Playthrough")',
		'local node = folder:WaitForChild("Root")',
	}
	for _, name in runtime do
		table.insert(lines, `node = node:WaitForChild({string.format("%q", name)})`)
	end
	table.insert(lines, last)
	return table.concat(lines, "\n")
end

local function child(parent: any, className: string, name: string): any
	local existing = parent:FindFirstChild(name)
	if existing then
		return existing
	end
	local created = roblox.Instance.new(className)
	created.Name = name
	created.Parent = parent
	return created
end

export type Built = { file: string, runtimeFrom: string, instrumented: number }

-- What Playthrough adds to a game, unparented: the folder for ReplicatedStorage (Root, with the
-- specs and the runtime, and the DataStores module), and the two harness scripts. The test build
-- puts them in the place file; the Studio plugin puts them in the open place for a run.
export type Harness = { folder: any, server: any, client: any, runtimeFrom: string }

-- What to mount for spec files the game does not build itself: each one's top folder (tests/,
-- or the file at the project's top), so helpers beside the specs (tests/shared) come too and
-- relative requires resolve as on disk. A spec inside another project (a folder with its own
-- playthrough.toml) mounts the top folder within that project instead.
function place.mounts(specs: { discover.SpecFile }): { string }
	local seen, out = {}, {}
	for _, spec in specs do
		local segments = paths.segments(spec.file)
		local base = 0
		for depth = 1, #segments - 1 do
			if fs.isFile(table.concat(segments, "/", 1, depth) .. "/playthrough.toml") then
				base = depth
			end
		end
		local top = table.concat(segments, "/", 1, base + 1)
		if not spec.game and not seen[top] then
			seen[top] = true
			table.insert(out, top)
		end
	end
	table.sort(out)
	return out
end

-- file -> the instance names from the DataModel down ({ "ServerScriptService", "Shop" }), from
-- the builder's sourcemap.
function place.instances(root: any): { [string]: { string } }
	local found: { [string]: { string } } = {}
	local function visit(node: any, trail: { string })
		for _, file in node.filePaths or {} do
			if string.match(file, "%.luau?$") then
				found[paths.normalize(file)] = table.clone(trail)
			end
		end
		for _, inner in node.children or {} do
			local deeper = table.clone(trail)
			table.insert(deeper, inner.name)
			visit(inner, deeper)
		end
	end
	visit(root, {})
	return found
end

function place.harness(builder: string, sources: { string }, runtime: string): Harness
	if not fs.isDir(place.WORK) then
		fs.writeDir(place.WORK)
	end
	local runtimeMount, runtimeFrom = place.runtimeMount(runtime)
	local mounts = {}
	for _, source in sources do
		local segments = paths.segments(source)
		-- A spec at the project's top is named as its instance is.
		if #segments == 1 and fs.isFile(source) then
			segments = { paths.instanceName(source) }
		end
		table.insert(mounts, { segments = segments, source = source })
	end
	table.insert(mounts, runtimeMount)
	local mountFile = paths.join(place.WORK, "mount.project.json")
	fs.writeFile(mountFile, mountProject(mounts))
	local mountModel = paths.join(place.WORK, "mount.rbxm")
	exec(builder, { "build", mountFile, "--output", mountModel })

	local folder = roblox.Instance.new("Folder")
	folder.Name = "Playthrough"
	local root = roblox.deserializeModel(fs.readFile(mountModel))[1]
	root.Name = "Root"
	root.Parent = folder

	local runtimePath = paths.segments(runtime)
	local server = roblox.Instance.new("Script")
	server.Name = "PlaythroughServer"
	server.Source = harness(runtimePath, "require(node).runServer(folder)")
	local client = roblox.Instance.new("LocalScript")
	client.Name = "PlaythroughClient"
	client.Source = harness(runtimePath, "require(node).runClient(folder)")

	-- The saves the game uses in a test build: ReplicatedStorage.Playthrough.DataStores.
	local dataStores = roblox.Instance.new("ModuleScript")
	dataStores.Name = "DataStores"
	dataStores.Source = harness(runtimePath, "return require(node).dataStores()")
	dataStores.Parent = folder

	return { folder = folder, server = server, client = client, runtimeFrom = runtimeFrom }
end

-- The project's sourcemap from the builder: each instance with the files it came from, as paths
-- from the current folder (the builder gives them from the project file's folder).
function place.sourcemap(projectFile: string, builder: string): any
	if not fs.isDir(place.WORK) then
		fs.writeDir(place.WORK)
	end
	-- A name of this process's own: runs side by side (test shards) share the work folder.
	local own = string.gsub(`{os.clock()}{tostring({})}`, "%W", "")
	local mapFile = paths.join(place.WORK, `sourcemap-{own}.json`)
	-- Folders with no scripts too: code finds them by path (Remo's `container`).
	local nonScripts = if builder == "argon" then "--non-scripts" else "--include-non-scripts"
	exec(builder, { "sourcemap", projectFile, "--output", mapFile, nonScripts })
	local folder = string.match(paths.normalize(projectFile), "^(.*)/[^/]*$")
	local function rebase(node: any)
		for index, file in node.filePaths or {} do
			node.filePaths[index] = paths.normalize(if folder then paths.join(folder, file) else file)
		end
		for _, inner in node.children or {} do
			rebase(inner)
		end
	end
	-- Rojo writes null for a project with no scripts yet.
	local map = serde.decode("json", fs.readFile(mapFile)) or { name = "Game", className = "DataModel" }
	fs.removeFile(mapFile)
	rebase(map)
	return map
end

-- Swaps the source of each script built from a file in `replace` (coverage's instrumented
-- copies). The builder's sourcemap says which file each instance came from; returns how many
-- changed.
local function replaceSources(game: any, map: any, replace: { [string]: string }): number
	local changed = 0
	local function visit(node: any, instance: any)
		for _, filePath in node.filePaths or {} do
			local source = replace[paths.normalize(filePath)]
			if source and instance:IsA("LuaSourceContainer") then
				instance.Source = source
				changed += 1
			end
		end
		local used: { [any]: boolean } = {}
		for _, childNode in node.children or {} do
			for _, candidate in instance:GetChildren() do
				if
					not used[candidate]
					and candidate.Name == childNode.name
					and candidate.ClassName == childNode.className
				then
					used[candidate] = true
					visit(childNode, candidate)
					break
				end
			end
		end
	end
	visit(map, game)
	return changed
end

-- Jest-Lua specs require JestGlobals: in an integration place every JestGlobals module of the
-- game, and one beside the runtime when there is none, returns Playthrough's, as the unit loader
-- does in Lune.
local function shimJest(game: any, root: any, runtime: string)
	local runtimePath = paths.segments(runtime)
	local source = harness(runtimePath, "return require(node).jestGlobals()")
	for _, instance in game:GetDescendants() do
		if instance.Name == "JestGlobals" and instance:IsA("ModuleScript") then
			instance.Source = source
		end
	end
	local parent = root
	for index = 1, #runtimePath - 1 do
		parent = parent and parent:FindFirstChild(runtimePath[index])
	end
	if parent and not parent:FindFirstChild("JestGlobals") then
		local module = roblox.Instance.new("ModuleScript")
		module.Name = "JestGlobals"
		module.Source = source
		module.Parent = parent
	end
	-- A Jest-Lua spec returns nothing, and Roblox refuses a module that does not return exactly one
	-- value; one that ends without a return gets `return nil` after its last line (lines stay put).
	local runtimeNode = parent and parent:FindFirstChild(runtimePath[#runtimePath])
	for _, instance in root:GetDescendants() do
		if
			instance:IsA("ModuleScript")
			and not (runtimeNode and instance:IsDescendantOf(runtimeNode))
			and pcall(luau.compile, instance.Source .. "\nreturn nil")
		then
			instance.Source ..= "\nreturn nil -- added by Playthrough: Roblox modules return a value"
		end
	end
end

-- Builds the test place and returns its path. `replace` swaps the sources of the game's own
-- scripts (for --coverage); the specs and the runtime are never changed. `builder` is "rojo" or
-- "argon". `integration` adds the JestGlobals stand-in, lets Jest-Lua specs load in Roblox, and
-- runs a spec the game builds itself (one beside the code) where the game has it, so it shares the
-- game's modules: such a spec gets `game`, its instance path.
function place.build(
	projectFile: string,
	builder: string,
	specs: { discover.SpecFile },
	runtime: string,
	replace: { [string]: string }?,
	integration: boolean?
): Built
	if not fs.isFile(projectFile) then
		error(`the project {projectFile} does not exist (set project in playthrough.toml)`, 0)
	end
	if not fs.isDir(place.WORK) then
		fs.writeDir(place.WORK)
	end
	local gameFile = paths.join(place.WORK, "game.rbxl")
	exec(builder, { "build", projectFile, "--output", gameFile })

	local game = roblox.deserializePlace(fs.readFile(gameFile))
	local map = if replace or integration then place.sourcemap(projectFile, builder) else nil
	local instrumented = if replace then replaceSources(game, map, replace) else 0
	if integration then
		local where = place.instances(map)
		for _, spec in specs do
			spec.game = where[spec.file]
		end
	end
	local made = place.harness(builder, place.mounts(specs), runtime)
	local replicated = game:GetService("ReplicatedStorage")
	local old = replicated:FindFirstChild("Playthrough")
	if old then
		old:Destroy()
	end
	made.folder.Parent = replicated
	made.server.Parent = game:GetService("ServerScriptService")
	made.client.Parent = child(game:GetService("StarterPlayer"), "StarterPlayerScripts", "StarterPlayerScripts")
	if integration then
		shimJest(game, made.folder:FindFirstChild("Root"), runtime)
	end

	local output = paths.join(place.WORK, "test.rbxl")
	fs.writeFile(output, roblox.serializePlace(game))
	return { file = output, runtimeFrom = made.runtimeFrom, instrumented = instrumented }
end

return place
