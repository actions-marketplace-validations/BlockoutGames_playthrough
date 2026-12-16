--!strict
-- A fake machine for the specs of the CLI's process code (commands, levels, Studio driving, MCP).
-- `system.install(name)` mocks @lune/process, @lune/net, @lune/stdio and @lune/task, and stubs
-- print, for every module the spec file loads after it. Files stay real, under build/system/<name>.
-- The programs the CLI starts answer as the real ones do, from what the CLI sends them:
--   rojo             builds the project file it is given into a real place or model, and its
--                    sourcemap, with @lune/roblox
--   Roblox Studio    reads the boot script it is given (boot.script, boot.session, boot.loop),
--                    "runs" each spec file the script names with `machine.studio.answer`, and
--                    answers in its session log under LOCALAPPDATA, or over the CLI's HTTP host
--   powershell       the hidden-desktop helper (starts that Studio) and the taskkill of stopTree
--   pgrep, pkill, kill   the same stopping off Windows
-- Anything else is "program not found" unless the spec adds it to `machine.programs`. @lune/fs is
-- a spy: the real files, with any call stubbable (`when(machine.fs.isFile, path).returns(true)`).

local Playthrough = require("../../packages/runtime/src")
local boot = require("../../packages/cli/src/studio/boot")
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local realTask = require("@lune/task")

local system = {}

local EXIT = table.freeze({})

-- Moves a folder out of the way, then deletes it if it can. On Windows a deleted folder that
-- something (an editor's file watcher, a virus scanner) still has open lingers, and a new one of
-- the same name cannot be made or read reliably; a renamed one frees its name at once.
-- The dot keeps spec discovery out of it.
local TOKEN = string.sub(serde.hash("sha256", `{os.time()}{os.clock()}{tostring({})}`), 1, 8) -- this run's
local discarded = 0
function system.discard(folder: string)
	if not fs.isDir(folder) then
		return
	end
	discarded += 1
	local trash = `{string.match(folder, "^(.*)/[^/]+$")}/.discarded-{TOKEN}-{discarded}`
	fs.move(folder, trash)
	pcall(fs.removeDir, trash)
end

export type Result = { ok: boolean, code: number, stdout: string, stderr: string }
-- What Studio does with one spec file: its result, then "crash" (Studio exits 1 at once, without
-- it), "hang" (Studio never answers until stopped), "quit" (a kept-open Studio quits after
-- posting it) or "closing" (quits too, but slowly enough that the next file is offered first);
-- `log` adds lines to its session log.
export type Answer = { result: any?, outcome: ("crash" | "hang" | "quit" | "closing")?, log: { string }? }

export type Launch = {
	executable: string,
	arguments: { string },
	placeFile: string,
	bootFile: string,
	pid: number,
	finished: boolean,
	killed: boolean,
	code: number,
	requests: { any }, -- what the boot script asked Studio to run
}

function system.passed(request: any): Answer
	return {
		result = {
			file = request.file,
			tests = { { name = "works", status = "passed", seconds = 0.1, steps = {}, logs = {} } },
			logs = {},
			seconds = 0.1,
		},
	}
end

function system.failed(request: any, message: string): Answer
	return {
		result = {
			file = request.file,
			tests = { { name = "works", status = "failed", error = message, seconds = 0.1, steps = {}, logs = {} } },
			logs = {},
			seconds = 0.1,
		},
	}
end

local function result(ok: boolean, stdout: string?, stderr: string?): Result
	return { ok = ok, code = if ok then 0 else 1, stdout = stdout or "", stderr = stderr or "" }
end
system.result = result

-- A path the CLI gave a program, as the real files take it wherever the specs run: the machine is
-- Windows, so the CLI writes backslashes.
local function slashed(path: string): string
	return (string.gsub(path, "\\", "/"))
end

-- A Windows command line split back into its arguments (the inverse of studio.commandLine, for
-- the paths it quotes).
local function split(line: string): { string }
	local out, current, quoted, any = {}, {}, false, false
	local index = 1
	while index <= #line do
		local char = string.sub(line, index, index)
		if char == "\\" and string.sub(line, index + 1, index + 1) == '"' then
			table.insert(current, '"')
			index += 1
		elseif char == '"' then
			quoted, any = not quoted, true
		elseif char == " " and not quoted then
			if #current > 0 or any then
				table.insert(out, table.concat(current))
			end
			current, any = {}, false
		else
			table.insert(current, char)
		end
		index += 1
	end
	if #current > 0 or any then
		table.insert(out, table.concat(current))
	end
	return out
end

-- Builds a Rojo project's tree as Rojo does, for the node kinds Playthrough's projects use. It reads
-- the machine's disk, so machine.chdir moves the files too.
local function build(rojoDisk: any, projectFile: string): (any, any)
	local project = serde.decode("json", rojoDisk.readFile(projectFile))
	local folder = string.match(projectFile, "^(.*)[/\\][^/\\]+$") or "."
	local function script(file: string): string
		return if string.match(file, "%.server%.luau?$")
			then "Script"
			elseif string.match(file, "%.client%.luau?$") then "LocalScript"
			else "ModuleScript"
	end
	local function fromPath(name: string, path: string, relative: string): (any, any)
		if rojoDisk.isFile(path) then
			local instance = roblox.Instance.new(script(path))
			instance.Name = name
			instance.Source = rojoDisk.readFile(path)
			return instance, { name = name, className = instance.ClassName, filePaths = { relative } }
		end
		-- A folder with an init module is that module, its other files its children.
		local init = if rojoDisk.isFile(`{path}/init.luau`) then `{path}/init.luau` else nil
		local instance = roblox.Instance.new(if init then "ModuleScript" else "Folder")
		instance.Name = name
		local node = { name = name, className = instance.ClassName, children = {}, filePaths = nil :: any }
		if init then
			instance.Source = rojoDisk.readFile(init)
			node.filePaths = { `{relative}/init.luau` }
		end
		local names = rojoDisk.readDir(path)
		table.sort(names)
		for _, entry in names do
			if entry == "init.luau" then
				continue
			end
			local stem = string.match(entry, "^(.-)%.server%.luau?$")
				or string.match(entry, "^(.-)%.client%.luau?$")
				or string.match(entry, "^(.-)%.luau?$")
			local full, rel = `{path}/{entry}`, `{relative}/{entry}`
			if rojoDisk.isDir(full) then
				local child, childNode = fromPath(entry, full, rel)
				child.Parent = instance
				table.insert(node.children, childNode)
			elseif stem then
				local child, childNode = fromPath(stem, full, rel)
				child.Parent = instance
				table.insert(node.children, childNode)
			end
		end
		return instance, node
	end
	local function visit(name: string, spec: any, parent: any?): (any, any)
		local instance, node
		if spec["$path"] then
			instance, node = fromPath(name, `{folder}/{spec["$path"]}`, spec["$path"])
		elseif spec["$className"] == "DataModel" then
			instance, node = roblox.Instance.new("DataModel"), { name = name, className = "DataModel", children = {} }
		elseif parent and parent.ClassName == "DataModel" then
			instance = parent:GetService(spec["$className"])
			node = { name = name, className = spec["$className"], children = {} }
		else
			instance = roblox.Instance.new(spec["$className"] or "Folder")
			instance.Name = name
			node = { name = name, className = instance.ClassName, children = {} }
		end
		node.children = node.children or {}
		for key, child in spec do
			if string.sub(key, 1, 1) ~= "$" then
				local childInstance, childNode = visit(key, child, instance)
				if childInstance.Parent ~= instance then
					childInstance.Parent = instance
				end
				table.insert(node.children, childNode)
			end
		end
		return instance, node
	end
	return visit(project.name, project.tree, nil)
end

local function rojo(rojoDisk: any, arguments: { string }): Result
	if arguments[1] == "--version" then
		return result(true, "Rojo 7.4.4\n")
	end
	local command, projectFile, output = arguments[1], arguments[2], arguments[4]
	if not rojoDisk.isFile(projectFile) then
		return result(false, "", `[ERROR rojo] Failed to load project {projectFile}\n`)
	end
	local instance, node = build(rojoDisk, projectFile)
	if command == "sourcemap" then
		rojoDisk.writeFile(output, serde.encode("json", node))
	elseif string.match(output, "%.rbxl$") then
		rojoDisk.writeFile(output, roblox.serializePlace(instance))
	else
		rojoDisk.writeFile(output, roblox.serializeModel({ instance }))
	end
	return result(true)
end

function system.install(name: string): any
	-- A folder of this run's own: another run at the same time (an editor running the tests on
	-- save) must not find its files changing under it. Earlier runs' folders go after an hour.
	if not fs.isDir("build/system") then
		fs.writeDir("build/system")
	end
	for _, entry in fs.readDir("build/system") do
		local old = `build/system/{entry}`
		local mine = string.sub(entry, 1, #name + 1) == `{name}-` or string.sub(entry, 1, 11) == ".discarded-"
		if mine and fs.metadata(old).modifiedAt then
			if os.time() - (fs.metadata(old).modifiedAt :: any).unixTimestamp > 3600 then
				pcall(system.discard, old)
			end
		end
	end
	local root = `build/system/{name}-{TOKEN}`
	fs.writeDir(root)

	local process = Playthrough.mock("@lune/process")
	local net = Playthrough.mock("@lune/net")
	local disk = Playthrough.spy("@lune/fs")
	local stdio = Playthrough.spy("@lune/stdio")
	local task = Playthrough.spy("@lune/task")
	local printed: { string } = {}
	Playthrough.stubGlobal("print", function(...: any)
		local parts = table.pack(...)
		for index = 1, parts.n do
			parts[index] = tostring(parts[index])
		end
		table.insert(printed, table.concat(parts :: any, " ", 1, parts.n))
	end)

	local machine: any = {
		root = root,
		process = process,
		net = net,
		fs = disk,
		stdio = stdio,
		task = task,
		programs = {} :: { [string]: (arguments: { string }, options: any) -> Result },
		servers = {} :: { [number]: any },
		taken = {} :: { [number]: boolean }, -- ports in use by something else
		launches = {} :: { Launch },
		input = {} :: { string }, -- lines stdin gives, then end of input
		stdout = {} :: { string },
		stderr = {} :: { string },
		studio = {
			answer = system.passed,
			http = true, -- false: the loop's HTTP never reaches the CLI, so Studio quits
			desktop = true, -- false: the hidden-desktop helper fails
			coverage = nil :: any, -- what an integration session's end marker carries
			logs = true, -- false: Studio writes no session log
			outputFile = false, -- true: Studio writes its log to --outputFile, as older builds did
			powershell = true, -- false: PowerShell is not there to start the hidden desktop
		},
	}

	-- A Windows PC wherever the specs run; a spec about another OS sets machine.process.os.
	process.os = "windows"
	process.env = {
		LOCALAPPDATA = `{root}/LocalAppData`,
		HOME = `{root}/home`,
		SESSIONNAME = "Console",
		NO_COLOR = "1",
	}
	process.args = {}

	-- Prints since the last call, one string.
	function machine.output(): string
		local text = table.concat(printed, "\n")
		table.clear(printed)
		return text
	end

	-- Writes files under the root (paths given from it) and returns the root.
	function machine.write(files: { [string]: string }): string
		for path, contents in files do
			local file = `{root}/{path}`
			local folder = string.match(file, "^(.*)/[^/]*$") :: string
			if not fs.isDir(folder) then
				fs.writeDir(folder)
			end
			fs.writeFile(file, contents)
		end
		return root
	end

	-- A Rojo project (a game with src/Shop.luau in ReplicatedStorage.Shared), `files` beside it,
	-- and its playthrough.toml: every folder under the root, coverage and the report's opening off,
	-- with `settings` over it ({ run = { retries = 1 } }). Returns the config file's path.
	function machine.project(settings: { [string]: any }?, files: { [string]: string }?): string
		local toml: { [string]: any } = {
			project = `{root}/default.project.json`,
			runtime = "packages/runtime/src",
			run = { specs = `{root}/tests/e2e` },
			unit = { specs = `{root}/tests/unit` },
			integration = { specs = `{root}/tests/integration` },
			report = { folder = `{root}/report`, open = "never" },
			coverage = { enabled = false, include = { `{root}/src` }, folder = `{root}/report/coverage` },
		}
		for _, folder in { "tests", "src", "work" } do
			system.discard(`{root}/{folder}`)
		end
		for key, value in (settings or {}) :: { [string]: any } do
			if type(value) == "table" and type(toml[key]) == "table" and #value == 0 then
				for inner, setting in value do
					toml[key][inner] = setting
				end
			else
				toml[key] = value
			end
		end
		machine.write({
			["default.project.json"] = serde.encode("json", {
				name = "Game",
				tree = {
					["$className"] = "DataModel",
					ReplicatedStorage = { ["$className"] = "ReplicatedStorage", Shared = { ["$path"] = "src" } },
					ServerScriptService = { ["$className"] = "ServerScriptService" },
				},
			}),
			["src/Shop.luau"] = "local Shop = {}\nfunction Shop.price(): number\n\treturn 10\nend\nreturn Shop\n",
			["playthrough.toml"] = serde.encode("toml", toml),
		})
		machine.write(files or {})
		return `{root}/playthrough.toml`
	end

	-- A spec file's source for a folder two below the root (tests/unit), for a project's files.
	function machine.spec(body: string?): string
		return 'local Playthrough = require("../../../../../packages/runtime/src")\n'
			.. "return Playthrough.spec(function()\n"
			.. (body or '\tPlaythrough.test("works", function() end)\n')
			.. "end)\n"
	end

	-- Runs the rest of the test as if the process had started in `folder` (from the repository):
	-- @lune/fs takes relative paths from there. For commands that write into the current folder.
	function machine.chdir(folder: string)
		local function at(path: any): any
			return if type(path) == "string"
					and not string.match(path, "^%a:")
					and string.sub(path, 1, 1) ~= "/"
				then (if path == "." then folder else `{folder}/{path}`)
				else path
		end
		for key, real in fs :: any do
			if type(real) == "function" and Playthrough.mocked(disk[key]) then
				Playthrough.mocked(disk[key]).mockImplementation(function(first: any, second: any, ...: any): ...any
					return real(at(first), if key == "move" or key == "copy" then at(second) else second, ...)
				end)
			end
		end
	end

	-- An installed Studio, where studio.find looks for one.
	function machine.installStudio(): string
		local file = `{root}/LocalAppData/Roblox/Versions/version-1/RobloxStudioBeta.exe`
		machine.write({ ["LocalAppData/Roblox/Versions/version-1/RobloxStudioBeta.exe"] = "" })
		fs.writeDir(`{root}/LocalAppData/Roblox/logs`)
		return file
	end

	local function respond(url: string, method: string, body: string?): any
		local port, path = string.match(url, "^http://127%.0%.0%.1:(%d+)(/.*)$")
		local server = machine.servers[tonumber(port) :: number]
		if not server then
			return nil
		end
		return server.handleRequest({ method = method, path = path, body = body, query = {}, headers = {} })
	end

	local logs = 0
	local function writeLog(launch: Launch, lines: { string })
		logs += 1
		if machine.studio.outputFile then
			local output = launch.arguments[(table.find(launch.arguments, "--outputFile") :: number) + 1]
			fs.writeFile(slashed(output), table.concat(lines, "\n"))
			return
		elseif not machine.studio.logs then
			return
		end
		local folder = `{process.env.LOCALAPPDATA}/Roblox/logs`
		if not fs.isDir(folder) then
			fs.writeDir(folder)
		end
		local header = `Command line: {table.concat(launch.arguments, " ")}`
		fs.writeFile(`{folder}/0.650_{logs}_Studio_x.log`, header .. "\n" .. table.concat(lines, "\n") .. "\n")
	end

	local function emit(lines: { string }, value: any)
		table.insert(lines, `{boot.MARKER}1/1 {serde.encode("json", value)}`)
	end

	-- One spec file: its answer's log lines go in, and its result is emitted unless it crashed or hung.
	local function answer(launch: Launch, request: any, lines: { string }): (any?, string?)
		table.insert(launch.requests, request)
		local given: Answer = machine.studio.answer(request)
		for _, line in (given.log or {}) :: { string } do
			table.insert(lines, line)
		end
		if given.outcome == "hang" then
			while not launch.killed do
				realTask.wait()
			end
			return nil, "hang"
		end
		return given.result, given.outcome
	end

	-- What Studio does with the boot script; returns its exit code.
	local function studio(launch: Launch): number
		local source = fs.readFile(launch.bootFile)
		local lines = {}
		local payload = string.match(source, "JSONDecode%(%[==%[(.-)%]==%]%)")
		if string.find(source, "args.integration = true", 1, true) then
			local args = serde.decode("json", payload :: string)
			for _, file in args.files do
				local value, outcome = answer(launch, file, lines)
				if outcome then
					writeLog(launch, lines)
					return 1
				end
				emit(lines, value)
			end
			emit(lines, { done = true, ran = #args.files, coverage = machine.studio.coverage })
			writeLog(launch, lines)
			return 0
		elseif payload then
			local value, outcome = answer(launch, serde.decode("json", payload), lines)
			if not outcome and value ~= nil then
				emit(lines, value)
			end
			writeLog(launch, lines)
			return if outcome then 1 else 0
		end
		local url = string.match(source, '"(http://127%.0%.0%.1:%d+/%x+/%d+)"')
		while machine.studio.http and url and not launch.killed do
			local response = respond(`{url}/next`, "GET")
			if response == nil or response.status ~= 200 then
				break
			elseif response.body ~= "" then
				local job = serde.decode("json", response.body)
				if job.stop then
					break
				end
				local value, outcome = answer(launch, job.request, lines)
				if outcome == "crash" or outcome == "hang" then
					writeLog(launch, lines)
					return 1
				end
				respond(`{url}/result`, "POST", if type(value) == "string" then value else serde.encode("json", value))
				if outcome == "closing" then
					realTask.wait(0.1)
				end
				if outcome == "quit" or outcome == "closing" then
					break
				end
			end
		end
		writeLog(launch, lines)
		return 0
	end

	local pids = 100
	local function child(launch: Launch?, said: { string }?, problem: string?): any
		local reading = table.clone(said or {})
		local self = {}
		self.stdout = {
			read = function(_: any): string?
				realTask.wait() -- reading waits for the program to say something
				return table.remove(reading, 1)
			end,
		}
		self.stderr = {
			readToEnd = function(_: any): string
				return problem or ""
			end,
		}
		function self.kill(_: any)
			if launch then
				launch.killed = true
			end
		end
		function self.status(_: any): { ok: boolean, code: number }
			while launch and not launch.finished do
				realTask.wait()
			end
			local code = if launch then launch.code else 1
			return { ok = code == 0, code = code }
		end
		return self
	end

	local function launchStudio(executable: string, arguments: { string }): Launch
		pids += 1
		local function after(flag: string): string
			return slashed(arguments[(table.find(arguments, flag) :: number) + 1])
		end
		local launch: Launch = {
			executable = executable,
			arguments = arguments,
			placeFile = after("--localPlaceFile"),
			bootFile = after("--runScriptFile"),
			pid = pids,
			finished = false,
			killed = false,
			code = 0,
			requests = {},
		}
		table.insert(machine.launches, launch)
		realTask.spawn(function()
			local code = studio(launch)
			launch.code = if launch.killed then 1 else code
			launch.finished = true
		end)
		return launch
	end

	local function isStudio(program: string): boolean
		return string.find(program, "RobloxStudio", 1, true) ~= nil
	end

	local function stopMatching(needle: string)
		for _, launch in machine.launches do
			if string.find(launch.placeFile, slashed(needle), 1, true) then
				launch.killed = true
			end
		end
	end

	machine.programs.rojo = function(arguments: { string }): Result
		return rojo(disk, arguments)
	end
	machine.programs.powershell = function(arguments: { string }): Result
		local command = arguments[#arguments]
		local needle = string.match(command, "%-like '%*(.-)%*'")
		if needle then
			stopMatching((string.gsub(needle, "''", "'")))
		end
		return result(true)
	end
	machine.programs.pgrep = function(arguments: { string }): Result
		local found = {}
		for _, launch in machine.launches do
			if string.find(launch.placeFile, slashed(arguments[2]), 1, true) and not launch.finished then
				table.insert(found, tostring(launch.pid))
			end
		end
		return result(true, table.concat(found, "\n"))
	end
	machine.programs.pkill = function(): Result
		return result(true)
	end
	machine.programs.kill = function(arguments: { string }): Result
		for _, launch in machine.launches do
			if tostring(launch.pid) == arguments[2] then
				launch.killed = true
			end
		end
		return result(true)
	end

	Playthrough.mocked(process.exec).mockImplementation(function(program: string, arguments: { string }?, options: any)
		local run = machine.programs[program]
		if not run then
			error("program not found", 0)
		end
		return run(arguments or {}, options)
	end)
	Playthrough.mocked(process.create).mockImplementation(function(program: string, arguments: { string }, options: any)
		if isStudio(program) then
			return child(launchStudio(program, arguments))
		elseif program == "powershell" and options and options.env and options.env.PLAYTHROUGH_DESKTOP_COMMAND then
			if not machine.studio.powershell then
				error("program not found\n[Stack Begin]", 0)
			elseif not machine.studio.desktop then
				return child(nil, {}, 'Exception calling "Start": Access is denied\r\nmore')
			end
			local words = split(options.env.PLAYTHROUGH_DESKTOP_COMMAND)
			local executable = table.remove(words, 1) :: string
			return child(launchStudio(executable, words), { "star", "ted\r\n" })
		end
		error("program not found", 0)
	end)
	-- Exiting ends the program: it unwinds to whoever ran it (machine.run).
	Playthrough.mocked(process.exit).mockImplementation(function(code: number)
		machine.exitCode = code
		error(EXIT, 0)
	end)

	-- Runs `body` as a program: returns its exit code, or nil when it returned without exiting.
	function machine.run(body: () -> ()): number?
		machine.exitCode = nil
		local ok, problem = pcall(body :: any)
		if not ok and problem ~= EXIT then
			error(problem, 0)
		end
		return machine.exitCode
	end
	Playthrough.mocked(net.serve).mockImplementation(function(port: number, config: any)
		if machine.taken[port] then
			error(`address 127.0.0.1:{port} is already in use`, 0)
		end
		machine.servers[port] = config
		return {
			stop = function()
				machine.servers[port] = nil
			end,
		}
	end)
	Playthrough.mocked(stdio.write).mockImplementation(function(text: string)
		table.insert(machine.stdout, text)
	end)
	Playthrough.mocked(stdio.ewrite).mockImplementation(function(text: string)
		table.insert(machine.stderr, text)
	end)
	Playthrough.mocked(stdio.readLine).mockImplementation(function(): string
		return table.remove(machine.input, 1) or ""
	end)
	-- Waits move a fake clock when the spec turned fake timers on, so timeouts pass at once.
	Playthrough.mocked(task.wait).mockImplementation(function(seconds: number?): number
		if pcall(Playthrough.timers.advance, seconds or 0) then
			realTask.wait()
			return seconds or 0
		end
		return realTask.wait(seconds)
	end)
	return machine
end

return system
