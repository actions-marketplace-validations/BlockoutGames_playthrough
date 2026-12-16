--!strict
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local backstage = require("../../../packages/backstage/src")
local loader = require("../../../packages/cli/src/unit/loader")
local test, expect = Playthrough.test, Playthrough.expect

-- A small project on disk, rebuilt before each test.
local ROOT = "build/loader-fixture"

local FILES: { [string]: string } = {
	["src/Shop/init.luau"] = 'return { price = require("@self/Price").price, sibling = require("./Other").name }',
	["src/Shop/Price.luau"] = "return { price = 10 }",
	["src/Boot/init.server.luau"] = 'return { price = require("@self/Price").price, sibling = require("./Other").name }',
	["src/Boot/Price.luau"] = "return { price = 20 }",
	["src/Other.luau"] = 'return { name = "other" }',
	["src/Counter.luau"] = "local count = 0\nreturn function() count += 1 return count end",
	["src/Uses.luau"] = 'local a = require("./Counter")\nlocal b = require("./Counter")\nreturn a == b',
	["src/Cycle.luau"] = 'return require("./CycleBack")',
	["src/CycleBack.luau"] = 'return require("./Cycle")',
	["src/Aliased.luau"] = 'return require("@game/Thing")',
	["src/Global.luau"] = "_G.seen = (_G.seen or 0) + 1\nreturn _G.seen",
	["src/Lune.luau"] = 'return require("@lune/serde").encode("json", { 1 })',
	["src/Clock.luau"] = "return { task = task, os = os, length = Vector3.new(3, 4, 0).Magnitude }",
	["DevPackages/Playthrough.lua"] = 'return require(script.Parent._Index["x"]["playthrough"])',
	["tests/Uses.spec.luau"] = 'return require("../DevPackages/Playthrough").marker',
	-- Aliases: tests/.luaurc names @src and @Runtime; the deeper .luaurc names @src again.
	["tests/.luaurc"] = '{ "aliases": { "src": "../src", "Runtime": "../DevPackages/Playthrough" } }',
	["tests/deep/.luaurc"] = '{ "aliases": { "src": "../../src/Shop" } }',
	["tests/Alias.spec.luau"] = 'return { require("@src/Other").name, require("@runtime").marker }',
	["tests/deep/Near.spec.luau"] = 'return require("@src/Price").price',
	-- tests/up has no .luaurc: its aliases come from tests/.
	["tests/up/First.spec.luau"] = 'return require("@src/Other").name',
	["tests/up/Second.spec.luau"] = 'return require("@src/Other").name',
	["bad/.luaurc"] = "{ not json",
	["bad/Uses.luau"] = 'return require("@src/Other")',
	["src/Bare.luau"] = 'return require("Other")',
	["src/Gone.luau"] = 'return require("./Nowhere")',
	["src/ByInstance.luau"] = 'return require(Instance.new("ModuleScript"))',
	-- A Wally package rooted in src/ by its project file, beside its dependency's link file.
	["Packages/_Index/a_pkg@1/Dep.lua"] = 'return "dep"',
	["Packages/_Index/a_pkg@1/pkg/src/init.luau"] = 'return { require("./Dep"), require("@self/client") }',
	["Packages/_Index/a_pkg@1/pkg/src/client.luau"] = 'return require("../Dep")',
	["Packages/_Index/a_pkg@1/pkg/src/lost.luau"] = 'return require("../Nope/Dep")',
	["src/Frameworks.luau"] = 'return { require("../Packages/JestGlobals"), require("../Packages/TestEZ") }',
}

local function make(): any
	if fs.isDir(ROOT) then
		fs.removeDir(ROOT)
	end
	for path, source in FILES do
		local file = `{ROOT}/{path}`
		local folder = string.match(file, "^(.*)/[^/]*$") :: string
		fs.writeDir(folder)
		fs.writeFile(file, source)
	end
	return loader.new({
		runtime = `{ROOT}/DevPackages/Playthrough`,
		runtimeFiles = {
			["init.luau"] = 'return { marker = require("@self/Shared/Marker") }',
			["Shared/Marker.luau"] = 'return "built-in"',
			["Shared/Clock.luau"] = "return task",
		},
		globals = {},
		timers = function()
			return { task = "fake task", os = "fake os" }
		end,
		jest = function()
			return "jest"
		end,
		testEZ = function()
			return "testez"
		end,
	})
end

return Playthrough.spec(function()
	test(
		"an init module, or Rojo's init.server script, reaches its children with @self and its siblings with ./",
		function()
			local shop = make().require(`{ROOT}/src/Shop/init.luau`)
			expect(shop.price).toBe(10)
			expect(shop.sibling).toBe("other")
			local boot = make().require(`{ROOT}/src/Boot/init.server.luau`)
			expect(boot.price).toBe(20)
			expect(boot.sibling).toBe("other")
		end
	)

	test("a module loads once and is shared", function()
		expect(make().require(`{ROOT}/src/Uses.luau`)).toBe(true)
	end)

	test("the runtime's path loads the built-in runtime, not Wally's link file", function()
		expect(make().require(`{ROOT}/tests/Uses.spec.luau`)).toBe("built-in")
	end)

	test("an alias comes from the nearest .luaurc that names it, any case, from its folder", function()
		local modules = make()
		expect(modules.require(`{ROOT}/tests/Alias.spec.luau`)).toEqual({ "other", "built-in" })
		expect(modules.require(`{ROOT}/tests/deep/Near.spec.luau`)).toBe(10)
	end)

	test("every module shares one _G, and @lune libraries load", function()
		local modules = make()
		expect(modules.require(`{ROOT}/src/Global.luau`)).toBe(1)
		expect(modules.require(`{ROOT}/src/Lune.luau`)).toBe("[1]")
	end)

	test("a cycle, an unknown alias and a missing file are named", function()
		local modules = make()
		expect(function()
			modules.require(`{ROOT}/src/Cycle.luau`)
		end).toThrow("requires itself through a cycle")
		expect(function()
			modules.require(`{ROOT}/src/Aliased.luau`)
		end).toThrow('cannot require "@game/Thing"')
		expect(function()
			modules.require(`{ROOT}/src/Missing.luau`)
		end).toThrow("no file at")
		expect(function()
			modules.require(`{ROOT}/src/Gone.luau`)
		end).toThrow(`no module at {ROOT}/src/Nowhere`)
		expect(function()
			modules.require(`{ROOT}/src/Bare.luau`)
		end).toThrow('cannot require "Other"; use a relative path or an alias')
		expect(function()
			modules.require(`{ROOT}/src/ByInstance.luau`)
		end).toThrow("cannot require ModuleScript: no module file behind it in the sourcemap")
		expect(function()
			modules.require(`{ROOT}/bad/Uses.luau`)
		end).toThrow(`{ROOT}/bad/.luaurc is not valid JSON`)
	end)

	test("an alias reaches up past folders with no .luaurc, for every file in them", function()
		local modules = make()
		expect(modules.require(`{ROOT}/tests/up/First.spec.luau`)).toBe("other")
		expect(modules.require(`{ROOT}/tests/up/Second.spec.luau`)).toBe("other")
	end)

	test("a package rooted in a subfolder reaches its dependencies through the instances", function()
		local index = `{ROOT}/Packages/_Index/a_pkg@1`
		local function module(name: string, file: string, children: { any }?): any
			return { name = name, className = "ModuleScript", filePaths = { `{index}/{file}` }, children = children }
		end
		make()
		local modules = loader.new({
			runtime = `{ROOT}/DevPackages/Playthrough`,
			tree = backstage.instances.new({
				name = "Game",
				className = "DataModel",
				children = {
					{
						name = "ReplicatedStorage",
						className = "ReplicatedStorage",
						children = {
							module("Dep", "Dep.lua"),
							module("pkg", "pkg/src/init.luau", {
								module("client", "pkg/src/client.luau"),
								module("lost", "pkg/src/lost.luau"),
							}),
						},
					},
				},
			}),
		})
		expect(modules.require(`{index}/pkg/src/init.luau`)).toEqual({ "dep", "dep" })
		expect(function()
			modules.require(`{index}/pkg/src/lost.luau`)
		end).toThrow("no module at")
	end)

	test("a path to JestGlobals or TestEZ loads the runtime's own", function()
		expect(make().require(`{ROOT}/src/Frameworks.luau`)).toEqual({ "jest", "testez" })
	end)

	test("modules get Roblox's datatypes and the timers' task and os; the runtime keeps the real ones", function()
		local modules = make()
		local clock = modules.require(`{ROOT}/src/Clock.luau`)
		expect(clock.task).toBe("fake task")
		expect(clock.os).toBe("fake os")
		expect(clock.length).toBe(5)
		expect(modules.require(`{ROOT}/DevPackages/Playthrough/Shared/Clock.luau`)).toBe(require("@lune/task"))
	end)

	test("a replaced source is loaded in place of the file", function()
		local modules = loader.new({
			runtime = "DevPackages/Playthrough",
			replace = { [`{ROOT}/src/Other.luau`] = 'return { name = "replaced" }' },
		})
		make()
		expect(modules.require(`{ROOT}/src/Other.luau`).name).toBe("replaced")
	end)

	test("a file that fails to compile fails the same way every time it is required", function()
		local modules = loader.new({
			runtime = "DevPackages/Playthrough",
			replace = { [`{ROOT}/src/Other.luau`] = "return (" },
		})
		make()
		for _ = 1, 2 do
			expect(function()
				modules.require(`{ROOT}/src/Other.luau`)
			end).toThrow("Other.luau:1")
		end
	end)

	test("hands a spec the replaced source to load itself, or the file's", function()
		local globals = {}
		loader.new({
			runtime = "DevPackages/Playthrough",
			replace = { [`{ROOT}/src/Other.luau`] = "return 1" },
			globals = globals,
		})
		make()
		local read = globals.__PT_SOURCE
		expect(read(`{ROOT}/src/Other.luau`)).toBe("return 1")
		expect(read(`{ROOT}/src/./Counter.luau`)).toBe(fs.readFile(`{ROOT}/src/Counter.luau`))
		expect(function()
			read(`{ROOT}/src/Missing.luau`)
		end).toThrow("no file at")
	end)
end)
