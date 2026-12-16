--!strict
local fs = require("@lune/fs")
local net = require("@lune/net")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Playthrough = require("../../../packages/runtime/src")
local boot = require("../../../packages/cli/src/studio/boot")
local host = require("../../../packages/cli/src/studio/host")
local test, expect = Playthrough.test, Playthrough.expect

local REQUEST: boot.Request = { file = "e2e/Shop.e2e.luau", path = { "e2e", "Shop.e2e" } }

return Playthrough.spec(function()
	test("a kept-open Studio's loop takes a file and posts its result back", function()
		local studios = host.new("unused", false, true)
		expect(studios.url).toContain("http://127.0.0.1:")
		-- What boot.loop does in Studio: ask for a file, run it, post the result.
		local asked: any = nil
		task.spawn(function()
			local response = net.request(`{studios.url}/1/next`)
			asked = serde.decode("json", response.body)
			net.request({
				url = `{studios.url}/1/result`,
				method = "POST",
				body = serde.encode("json", { file = asked.request.file, tests = {}, logs = {}, seconds = 1 }),
			})
		end)
		local result, taken = host.offer(studios, 1, REQUEST, 10, function()
			return true
		end)
		expect(taken).toBe(true)
		expect(asked.request.path).toEqual({ "e2e", "Shop.e2e" })
		expect(result.file).toBe("e2e/Shop.e2e.luau")
		-- Without the run's token in the path, nothing is handed out.
		local stranger = net.request(`{string.gsub(studios.url, "/%x+$", "/0000")}/1/next`)
		expect(stranger.statusCode).toBe(404)
		host.close(studios)
	end)

	test("no result: offer gives up when the Studio is gone or the time is up", function()
		local studios = host.new("unused", false, true)
		local result, taken = host.offer(studios, 2, REQUEST, 10, function()
			return false
		end)
		expect(result).toBeNil()
		expect(taken).toBe(false)
		expect(host.offer(studios, 2, REQUEST, 0.1, function()
			return true
		end)).toBeNil()
		host.close(studios)
	end)

	test("reuse off starts no server", function()
		expect(host.new("unused", false, false).url).toBe("")
	end)

	test("the loop script talks to the given address and keeps the game's own HttpEnabled", function()
		local source = boot.loop("http://127.0.0.1:34880/abc/1")
		expect(source).toContain('"http://127.0.0.1:34880/abc/1"')
		expect(source).toContain("HttpService.HttpEnabled = ownHttp")
		expect(source).toContain("runOne(job.request, fresh)")
	end)

	test("a kept-open Studio that quits between files, or as the next is offered, is replaced", function()
		local launches: { any } = {}
		Playthrough.mock("packages/cli/src/studio/studio.luau", {
			launch = function(_: string, placeFile: string, bootFile: string): any
				local launched =
					{ finished = false, code = 0, launchedAt = 0, placeFile = placeFile, bootFile = bootFile }
				table.insert(launches, launched)
				return launched
			end,
			log = function(): string
				return "what Studio wrote"
			end,
			stop = function() end,
		})
		local hosts = require("../../../packages/cli/src/studio/host")
		local place = require("../../../packages/cli/src/studio/place")
		place.WORK = `build/system/.host-{string.format("%x", math.floor(os.clock() * 1e6))}`
		fs.writeDir(place.WORK)
		local studios = hosts.new("studio", true, true)
		-- Runs one file on worker 1, answering as boot.loop does once Studio number `launch` is up:
		-- it asks for the file, then posts its result.
		local function runOn(launch: number, before: (() -> ())?): any
			local outcome: any = nil
			task.spawn(function()
				outcome = hosts.run(studios, 1, "game.rbxl", REQUEST, 10)
			end)
			if before then
				before()
			end
			while #launches < launch do
				task.wait()
			end
			local job = serde.decode("json", net.request(`{studios.url}/1/next`).body)
			net.request({
				url = `{studios.url}/1/result`,
				method = "POST",
				body = serde.encode("json", { file = job.request.file, tests = {}, logs = {}, seconds = 1 }),
			})
			while not outcome do
				task.wait()
			end
			return outcome
		end
		expect(runOn(1).result.file).toBe(REQUEST.file)
		launches[1].finished = true -- it quits before the next file is offered
		expect(runOn(2).result.file).toBe(REQUEST.file)
		expect(fs.readFile(`{place.WORK}/log-worker-1-1.txt`)).toBe("what Studio wrote")
		-- Offered the next file, it quits without taking it: the file runs in a new Studio.
		expect(runOn(3, function()
			launches[2].finished = true
		end).result.file).toBe(REQUEST.file)
		launches[3].finished = true
		hosts.close(studios)
		fs.removeDir(place.WORK)
	end)
end)
