--!strict
-- Loads a project's modules in Lune the way Roblox's require-by-string does, so unit specs can
-- require the game's pure modules by relative path:
--   "./Sibling", "../Up/Module"    from a module's folder (from an init's parent folder)
--   "@self/Child"                  from an init module's own folder
--   "@lune/..."                    Lune's own libraries
--   "@name/..."                    an alias from the nearest .luaurc above the requiring file
-- Every module is loaded once and shared, so a spec and the code under test see one copy.
--
-- Code written for Roblox requires instances instead: with the project's sourcemap (`tree`),
-- each module gets `script` and `game`, and `require(script.Parent.Module)` loads the file the
-- instance was built from (in a stage, a ModuleScript the code made runs its Source). A require of JestGlobals, by instance or by path, gets `jest()`:
-- Jest-Lua's globals on Playthrough's runner; one of TestEZ gets `testEZ()`. Every module also gets Roblox's datatypes
-- (Backstage's datatypes.luau), and `task` and `os` from the runtime's Timers, so a spec's fake timers reach
-- the code it requires; the runtime's own modules keep the real ones.
--
-- The runtime is special: a Wally install puts a link file at `runtime`
-- (DevPackages/Playthrough.lua) that only works inside Roblox, so a require that lands on the
-- runtime's path loads the runtime from `runtimeFiles` instead (the copy built into the CLI).

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Protocol = require("../../../runtime/src/Shared/Protocol")
local backstage = require("../../../backstage/src")
local paths = require("../util/paths")
local sourcemap = require("./sourcemap")

local loader = {}

export type Options = {
	runtime: string, -- where specs require Playthrough from: "DevPackages/Playthrough"
	runtimeFiles: { [string]: string }?, -- the runtime's sources by path inside it; nil: read `runtime` from disk
	replace: { [string]: string }?, -- sources to load in place of files: coverage's instrumented copies
	globals: { [any]: any }?, -- the `_G` every module shares (one per loader by default)
	tree: sourcemap.Tree?, -- the project's instances, for `script`, `game` and requires by instance
	treeProblem: string?, -- why there is no tree, for the error of a spec that needs one
	jest: (() -> any)?, -- the JestGlobals stand-in
	testEZ: (() -> any)?, -- the TestEZ stand-in
	timers: (() -> any)?, -- the runtime's Timers, whose task and os stand in for the real ones
	environment: { [string]: any }?, -- globals every module gets over the defaults: a stage's engine
	-- Globals stubbed on another loader (the run's, for a stage's): every module gets them too.
	stubs: (() -> { [string]: any })?,
	-- Read the tree's files and .luaurc files up front, so a require never waits on the disk: a
	-- disk read yields, and a stage thread that waits on Lune fails its stage call (a stage's loader).
	preread: boolean?,
}

export type Loader = {
	-- Loads a file by its path from the project root; `extra` adds globals for that file alone.
	require: (path: string, extra: { [string]: any }?) -> any,
	-- Makes every later require of a file (a path with or without its extension), of an "@lune/"
	-- library or of a ModuleScript instance return `value`; returns what puts the previous one back.
	mock: (path: any, value: any) -> () -> (),
	-- Makes every module loaded later see the global `name` as `value`; returns the undo.
	global: (name: string, value: any) -> () -> (),
	stubbed: () -> { [string]: any }, -- the globals `global` has stubbed now, by name
	-- From now until restore, files outside the runtime load afresh, into a cache of their own that
	-- each mock empties, so mocks reach the modules required after them: Playthrough.mock.
	isolate: () -> (),
	-- Ends isolate, and forgets `file` (the spec) so a retry loads it, and its mocks, again.
	restore: (file: string) -> (),
	-- Each module loaded so far, once, as it finished loading: its file, or a ModuleScript made at
	-- run time by its full name.
	loaded: () -> { string },
}

local function parent(path: string): string
	local segments = paths.segments(path)
	table.remove(segments)
	return table.concat(segments, "/")
end

-- Folds "." and ".." out of a relative path.
local function collapse(path: string): string
	local out = {}
	for _, segment in string.split(paths.normalize(path), "/") do
		if segment == ".." then
			assert(#out > 0 and out[#out] ~= "..", `{path} leaves the project folder`)
			table.remove(out)
		elseif segment ~= "." and segment ~= "" then
			table.insert(out, segment)
		end
	end
	return table.concat(out, "/")
end

-- init.luau, and Rojo's init.server.luau and init.client.luau: each stands for its folder.
-- The tree's files and the .luaurc files above them, by tree root: read once, shared by the
-- stages of a run. false: no such .luaurc.
local prereads: { [any]: { [string]: string | false } } = setmetatable({}, { __mode = "k" }) :: any

local function prereadOf(root: any): { [string]: string | false }
	local cached = prereads[root]
	if cached then
		return cached
	end
	local sources: { [string]: string | false } = {}
	local function visit(node: any)
		for _, file in node.filePaths or {} do
			file = paths.normalize(file)
			if string.match(file, "%.luau?$") and fs.isFile(file) then
				sources[file] = fs.readFile(file)
				local folder = file
				repeat
					folder = string.match(folder, "^(.*)/[^/]*$") or ""
					local luaurc = if folder == "" then ".luaurc" else `{folder}/.luaurc`
					if sources[luaurc] == nil then
						sources[luaurc] = if fs.isFile(luaurc) then fs.readFile(luaurc) else false
					end
				until folder == ""
			end
		end
		for _, child in node.children or {} do
			visit(child)
		end
	end
	visit(root)
	prereads[root] = sources
	return sources
end

local function isInit(file: string): boolean
	local name = paths.segments(file)
	local stem = string.match(name[#name], "^(.-)%.luau?$")
	return stem == "init" or stem == "init.server" or stem == "init.client"
end

function loader.new(options: Options): Loader
	local runtimeRoot = collapse(options.runtime)
	-- The modules loaded and the mocks, each by file or "@lune/" name; `scope` while isolated.
	type Registry = {
		files: { [string]: { value: any } },
		mocks: { [string]: { value: any } },
		globals: { [string]: { value: any } },
	}
	local main: Registry = { files = {}, mocks = {}, globals = {} }
	local scope: Registry? = nil
	-- Mocked modules and modules made at run time, by instance. Held strongly: the instance stays
	-- the same value for as long as the loader lives.
	local instanceMocks: { [any]: { value: any } } = {}
	local madeCount = 0 -- modules made at run time, each loaded under a name of its own
	local order: { string } = {} -- loaded, for `loaded`
	local seen: { [string]: boolean } = {}
	local loading: { [string]: boolean } = {}
	local shared = options.globals or {}
	local timers: any = nil -- the Timers module, once a module outside the runtime needs it
	local sources = if options.preread and options.tree then prereadOf(options.tree.root) else nil

	-- A file's text from the disk, or nil; with `sources`, a file read up front is not read again.
	local function disk(file: string): string?
		local known = if sources then sources[file] else nil
		if known ~= nil then
			return if type(known) == "string" then known else nil
		end
		return if fs.isFile(file) then fs.readFile(file) else nil
	end

	-- Each folder's .luaurc aliases, lowercased as Luau compares them; false for a folder with none.
	local luaurcs: { [string]: { [string]: string } | false } = {}
	local function aliasesIn(folder: string): { [string]: string }?
		local cached = luaurcs[folder]
		if cached == false then
			return nil
		elseif cached ~= nil then
			return cached :: { [string]: string }
		end
		local file = if folder == "" then ".luaurc" else `{folder}/.luaurc`
		local found: { [string]: string }? = nil
		local text = disk(file)
		if text then
			local ok, config = pcall(function(): any
				return serde.decode("json", text)
			end)
			if not ok then
				error(`{file} is not valid JSON: {config}`, 0)
			end
			local aliases: { [string]: string } = {}
			for name, target in (config.aliases or {}) :: { [string]: string } do
				aliases[string.lower(name)] = target
			end
			found = aliases
		end
		luaurcs[folder] = found or false
		return found
	end

	-- Where alias `name` points for `file`: the nearest .luaurc above it that names it, its path
	-- taken from that .luaurc's folder.
	local function alias(file: string, name: string): string?
		local folder = parent(file)
		while true do
			local aliases = aliasesIn(folder)
			local target = if aliases then aliases[string.lower(name)] else nil
			if target then
				return collapse(if folder == "" then target else `{folder}/{target}`)
			elseif folder == "" then
				return nil
			end
			folder = parent(folder)
		end
	end

	local function inRuntime(file: string): boolean
		return string.sub(file, 1, #runtimeRoot + 1) == runtimeRoot .. "/"
	end

	local function registryFor(file: string): Registry
		return if scope and not inRuntime(file) then scope else main
	end

	local function lune(from: string, name: string): any
		local mocked = registryFor(from).mocks[name]
		if mocked then
			return mocked.value
		end
		return require(name) :: any
	end

	-- The source of a file, from the built-in runtime when it lies under the runtime's path.
	-- `early`: only a source in memory, no disk read.
	local function read(file: string, early: boolean?): string?
		local replaced = options.replace and options.replace[file]
		if replaced then
			return replaced -- a source with no file behind it: the test generator's probe specs
		end
		local files = options.runtimeFiles
		if files then
			if file == runtimeRoot .. ".luau" or file == runtimeRoot .. ".lua" then
				return nil -- the Wally link file; the runtime's init stands in for it
			end
			local prefix = runtimeRoot .. "/"
			if string.sub(file, 1, #prefix) == prefix then
				return files[string.sub(file, #prefix + 1)]
			end
		end
		if early then
			return if sources then sources[file] or nil else nil
		end
		return disk(file)
	end

	-- The file a module path names: the path with an extension, or its folder's init. Under the
	-- built-in runtime the link file reads as missing, so its init is found.
	-- Every candidate is looked for in memory before any is looked for on disk.
	local function find(modulePath: string): (string?, string?)
		for _, early in { true, false } do
			for _, file in
				{
					modulePath .. ".luau",
					modulePath .. ".lua",
					`{modulePath}/init.luau`,
					`{modulePath}/init.lua`,
				}
			do
				local source = read(file, early)
				if source then
					return file, source
				end
			end
		end
		return nil, nil
	end

	local load: (file: string, source: string, extra: { [string]: any }?) -> any

	-- A `script` that is not there explains why the first time a module touches it.
	local function absent(reason: string): any
		return setmetatable({}, {
			__index = function()
				error(reason, 2)
			end,
		})
	end

	-- The instance a relative path names from a script: "./" starts at its parent, "../" one above.
	local function walk(node: any, path: string): any
		node = node and node.Parent
		for _, segment in string.split(path, "/") do
			if node == nil then
				return nil
			elseif segment == ".." then
				node = node.Parent
			elseif segment ~= "." and segment ~= "" then
				node = node:FindFirstChild(segment)
			end
		end
		return node
	end

	local function requireFrom(file: string): (path: any) -> any
		return function(path: any): any
			local tree = options.tree
			if type(path) ~= "string" then
				if instanceMocks[path] then
					return instanceMocks[path].value
				elseif tree and tree.nameOf(path) == "JestGlobals" and options.jest then
					return options.jest()
				elseif tree and tree.nameOf(path) == "TestEZ" and options.testEZ then
					return options.testEZ()
				end
				local target = if tree then tree.fileOf(path) else nil
				local source = if target then read(target) else nil
				if target and source then
					return load(target, source)
				end
				-- A module the code made at run time runs its Source, once, with itself as `script`.
				local name, made = nil, nil
				if tree and tree.sourceOf then
					name, made = tree.sourceOf(path)
				end
				if not name or not made then
					error(`{file}: cannot require {tostring(path)}: no module file behind it in the sourcemap`, 2)
				end
				madeCount += 1
				local value = load(`{name}#{madeCount}`, made, { script = path })
				instanceMocks[path] = { value = value }
				return value
			end
			local segments = string.split(path, "/")
			if segments[#segments] == "JestGlobals" and options.jest then
				return options.jest()
			elseif segments[#segments] == "TestEZ" and options.testEZ then
				return options.testEZ()
			end
			if string.sub(path, 1, 6) == "@lune/" then
				return lune(file, path)
			end
			local base
			if string.sub(path, 1, 6) == "@self/" then
				assert(isInit(file), `{file}: @self is for init modules; use ./ here`)
				base = parent(file)
				path = string.sub(path, 7)
			elseif string.sub(path, 1, 2) == "./" or string.sub(path, 1, 3) == "../" then
				-- An init module stands for its folder, so its siblings are the folder's.
				base = if isInit(file) then parent(parent(file)) else parent(file)
			elseif string.sub(path, 1, 1) == "@" then
				local name, rest = string.match(path, "^@([^/]+)/?(.*)$")
				local target = if name then alias(file, name) else nil
				if not target then
					error(`{file}: cannot require {string.format("%q", path)}: no .luaurc above it names @{name}`, 2)
				end
				base = ""
				path = if rest == "" then target else `{target}/{rest}`
			else
				error(`{file}: cannot require {string.format("%q", path)}; use a relative path or an alias`, 2)
			end
			local modulePath = collapse(if base == "" then path else `{base}/{path}`)
			local target, source = find(modulePath)
			if not target and tree and string.sub(path, 1, 1) == "." then
				-- A package whose project file roots it in a subfolder (Wally's `"$path": "src"`)
				-- has no folder on disk for "../": walk the instances, as Roblox does.
				local node = walk(tree.scriptOf(file), path)
				target = if node then tree.fileOf(node) else nil
				source = if target then read(target) else nil
			end
			if not target or not source then
				error(`{file}: no module at {modulePath}`, 2)
			end
			return load(target, source)
		end
	end

	function load(file: string, source: string, extra: { [string]: any }?): any
		local registry = registryFor(file)
		local cached = registry.mocks[file] or registry.files[file]
		if cached then
			return cached.value
		end
		source = if options.replace and options.replace[file] then options.replace[file] else source
		assert(not loading[file], `{file} requires itself through a cycle`)
		-- "@" makes tracebacks show the path as it is, so a failure's line can be found.
		local tree = options.tree
		local noTree = `script and game need the project's sourcemap: {options.treeProblem or "none was made"}`
		if timers == nil and not inRuntime(file) then
			timers = (options.timers and options.timers()) or false
		end
		local clock = if timers and not inRuntime(file) then timers else { task = task, os = os }
		local environment: { [string]: any } = {
			require = requireFrom(file),
			task = clock.task,
			os = clock.os,
			_G = shared,
			script = if tree
				then tree.scriptOf(file) or absent(`{file} is not in the project's sourcemap, so it has no script`)
				else absent(noTree),
			game = if tree then tree.game else absent(noTree),
			workspace = if tree then tree.game:GetService("Workspace") else absent(noTree),
		}
		for name, value in backstage.datatypes.globals do
			environment[name] = value
		end
		for name, value in (options.environment or {}) :: { [string]: any } do
			environment[name] = value
		end
		for name, value in (if options.stubs then options.stubs() else {}) :: { [string]: any } do
			environment[name] = value
		end
		for name, stub in registry.globals do
			environment[name] = stub.value
		end
		for name, value in (extra or {}) :: { [string]: any } do
			environment[name] = value
		end
		local chunk = luau.load(source, { debugName = `@{file}`, environment = environment })
		-- Set only around the run: a file that failed to compile is not left loading, so a later
		-- require of it fails as it did, not as a cycle.
		loading[file] = true
		local ok, value = pcall(chunk)
		loading[file] = nil
		if not ok then
			error(value, 0)
		end
		registry.files[file] = { value = value }
		local name = string.gsub(file, "#%d+$", "")
		if not seen[name] then
			seen[name] = true
			table.insert(order, name)
		end
		return value
	end

	-- Playthrough.source: for a spec that loads source itself (its own stand-ins for the engine),
	-- so that source is counted too when coverage is measured. The run's loader sets it; a stage's
	-- loader shares that _G and must not replace it, or the run would keep the latest stage alive.
	shared[Protocol.SOURCE_GLOBAL] = shared[Protocol.SOURCE_GLOBAL]
		or function(path: string): string
			local file = collapse(path)
			local source = (options.replace and options.replace[file]) or read(file)
			if not source then
				error(`no file at {file}`, 2)
			end
			return source
		end

	-- Sets one entry of a registry's mocks or globals; in a scope the modules loaded so far go, so
	-- later requires see it. Returns what puts the previous entry back.
	local function replace(registry: Registry, kind: "mocks" | "globals", key: string, value: any): () -> ()
		local entries: { [string]: { value: any } } = (registry :: any)[kind]
		local previous = entries[key]
		local function set(entry: { value: any }?)
			entries[key] = entry :: any
			if registry == scope then
				table.clear(registry.files)
			end
		end
		set({ value = value })
		return function()
			set(previous)
		end
	end

	-- The file a path from the project root names, with or without its extension.
	local function resolve(path: string): (string, string)
		local file = collapse(path)
		local source = read(file)
		if source then
			return file, source
		end
		local found, foundSource = find(file)
		if not found or not foundSource then
			error(`no file at {file}`, 3)
		end
		return found, foundSource
	end

	return {
		require = function(path: string, extra: { [string]: any }?): any
			if string.sub(path, 1, 6) == "@lune/" then
				return lune("", path)
			end
			local file, source = resolve(path)
			return load(file, source, extra)
		end,
		mock = function(path: any, value: any): () -> ()
			if type(path) ~= "string" then
				local previous = instanceMocks[path]
				instanceMocks[path] = { value = value }
				return function()
					instanceMocks[path] = previous
				end
			end
			local key = if string.sub(path, 1, 6) == "@lune/" then path else (resolve(path))
			return replace(registryFor(key), "mocks", key, value)
		end,
		global = function(name: string, value: any): () -> ()
			return replace(scope or main, "globals", name, value)
		end,
		stubbed = function(): { [string]: any }
			local values = {}
			for _, registry in { main, scope or main } do
				for name, stub in registry.globals do
					values[name] = stub.value
				end
			end
			return values
		end,
		isolate = function()
			scope = scope or { files = {}, mocks = {}, globals = {} }
		end,
		restore = function(file: string)
			if scope then
				scope = nil
				main.files[file] = nil
			end
		end,
		loaded = function(): { string }
			return table.clone(order)
		end,
	}
end

return loader
