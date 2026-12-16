--!strict
-- Playthrough's own entry points: a file's source and stages for unit specs, the session's saves
-- and the harness scripts' starts, here in stages.
local Playthrough = require("../../packages/runtime/src")
local Protocol = require("../../packages/runtime/src/Shared/Protocol")
local test, expect = Playthrough.test, Playthrough.expect

-- Runs `body` with `_G[name]` gone, as outside a unit run, and puts it back.
local function without(name: string, body: () -> ()): (boolean, any)
	-- selene: allow(global_usage) -- the unit run keeps these in the shared _G
	local shared: any = _G
	local saved = shared[name]
	shared[name] = nil
	local ok, problem = pcall(body :: any)
	shared[name] = saved
	return ok, problem
end

return Playthrough.spec(function()
	test("source reads a project file for a spec that loads it itself, in unit specs only", function()
		expect(Playthrough.source("tests/runtime/Shared/Doubles/Waits.luau")).toContain("function Waits.forever")
		expect(function()
			Playthrough.source("tests/runtime/Missing.luau")
		end).toThrow("no file at tests/runtime/Missing.luau")
		local ok, problem = without(Protocol.SOURCE_GLOBAL, function()
			Playthrough.source("tests/runtime/Shared/Doubles/Waits.luau")
		end)
		expect(ok).toBe(false)
		expect(tostring(problem)).toContain("Playthrough.source works in unit specs only")
	end)

	test("a stage outside a unit run says the engine is real there", function()
		local ok, problem = without(Protocol.BACKSTAGE_GLOBAL, function()
			Playthrough.backstage()
		end)
		expect(ok).toBe(false)
		expect(tostring(problem)).toContain("backstage() is for unit specs")
	end)

	test("dataStores is the session's saves, seeded from the run's arguments", function()
		local stage = Playthrough.backstage()
		stage:stub("StudioTestService", "GetTestArgs", function()
			return { dataStores = { PlayerData = { ["Player_1"] = { coins = 5 } } } }
		end)
		local P = stage:require("packages/runtime/src/init.luau")
		expect(P.dataStores():GetDataStore("PlayerData"):GetAsync("Player_1")).toEqual({ coins = 5 })
		expect(P.dataStores()).toBe(P.dataStores())
	end)

	test("the harness scripts stay out of a session Playthrough did not start", function()
		local server = Playthrough.backstage()
		server:stub("StudioTestService", "GetTestArgs", function()
			return { playthrough = false }
		end)
		local folder = server.Instance.new("Folder")
		folder.Name = "Playthrough"
		folder.Parent = server.game:GetService("ReplicatedStorage")
		server:require("packages/runtime/src/init.luau").runServer(folder)
		expect(folder:FindFirstChild(Protocol.CHANNEL)).toBeNil()
		local client = Playthrough.backstage({ side = "client", server = server })
		local mirror = client.Instance.new("Folder")
		mirror.Name = "Playthrough"
		mirror.Parent = client.game:GetService("ReplicatedStorage")
		client:require("packages/runtime/src/init.luau").runClient(mirror) -- gives up waiting for the channel
		expect(client:output()).toEqual({})
	end)
end)
