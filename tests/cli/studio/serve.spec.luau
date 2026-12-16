--!strict
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local server = require("../../../packages/cli/src/studio/server")
local watch = require("../../../packages/cli/src/studio/watch")
local test, expect = Playthrough.test, Playthrough.expect

local settings: any = {
	project = "fixtures/demo/default.project.json",
	builder = "rojo",
	runtime = "packages/runtime/src",
	run = { specs = "fixtures/demo/e2e", ignore = {} },
	unit = { specs = "fixtures/demo/tests/unit", ignore = {} },
	integration = { specs = "fixtures/demo/tests/integration", ignore = {} },
	report = { folder = ".playthrough/work/test-serve-report" },
}

-- A POST carries the plugin's header unless `bare`, as a web page's request would not.
local function call(handle: any, method: string, path: string, body: string?, extra: any?): (number, any)
	local request = { method = method, path = path, body = body, headers = { [server.HEADER] = "1" }, query = {} }
	for key, value in extra or {} do
		(request :: any)[key] = value
	end
	local response = handle(request)
	return response.status, serde.decode("json", response.body)
end

local function find(node: any, name: string): any
	for _, child in node.children do
		if child.name == name then
			return child
		end
	end
	return nil
end

return Playthrough.spec(function()
	local received: { any } = {}
	local handle = server.handler(settings, {
		version = "1.2.3",
		onResult = function(result)
			table.insert(received, result)
		end,
	})

	test("info and the spec files", function()
		local status, info = call(handle, "GET", "/api/info")
		expect(status).toBe(200)
		expect(info).toEqual({
			name = "playthrough",
			version = "1.2.3",
			project = settings.project,
			report = settings.report.folder,
		})
		local _, specs = call(handle, "GET", "/api/specs")
		expect(specs).toContainEqual({
			file = "fixtures/demo/e2e/Shop.e2e.luau",
			path = { "fixtures", "demo", "e2e", "Shop.e2e" },
		})
	end)

	test("the harness: the specs and the runtime under Root, and the three scripts", function()
		local status, harness = call(handle, "GET", "/api/harness")
		expect(status).toBe(200)
		expect(harness.folder.name).toBe("Playthrough")
		local root = find(harness.folder, "Root")
		local e2e = find(find(find(root, "fixtures"), "demo"), "e2e")
		local shop = find(e2e, "Shop.e2e")
		expect(shop.className).toBe("ModuleScript")
		expect(shop.source).toContain("Playthrough.spec")
		expect(find(harness.folder, "DataStores").source).toContain("dataStores()")
		expect(harness.server.className).toBe("Script")
		expect(harness.server.source).toContain("runServer")
		expect(harness.client.className).toBe("LocalScript")
	end)

	test("a result is handed on; anything else is refused", function()
		local result = { file = "e2e/Shop.e2e.luau", tests = {}, logs = {}, seconds = 1 }
		expect((call(handle, "POST", "/api/results", serde.encode("json", result)))).toBe(200)
		expect(received[#received].file).toBe("e2e/Shop.e2e.luau")
		expect((call(handle, "POST", "/api/results", "{}"))).toBe(400)
		expect((call(handle, "POST", "/api/results", "not json"))).toBe(400)
		local status, body = call(handle, "GET", "/nope")
		expect(status).toBe(404)
		expect(body.error).toContain("GET /nope")
	end)

	test("a POST without the plugin's header is refused, as a web page's would be", function()
		local result = { file = "e2e/Shop.e2e.luau", tests = {}, logs = {}, seconds = 1 }
		local status, body = call(handle, "POST", "/api/results", serde.encode("json", result), { headers = {} })
		expect(status).toBe(403)
		expect(body.error).toContain(server.HEADER)
	end)

	test("open takes only a plain project path", function()
		local opened: { any } = {}
		local opening = server.handler(settings, {
			version = "1",
			onResult = function() end,
			open = function(file, line)
				table.insert(opened, { file = file, line = line })
				return true, nil
			end,
		})
		local open = function(value: any)
			return (call(opening, "POST", "/api/open", serde.encode("json", value)))
		end
		expect(open({ file = "e2e/Shop.e2e.luau", line = 12 })).toBe(200)
		expect(opened[1]).toEqual({ file = "e2e/Shop.e2e.luau", line = 12 })
		for _, bad in { "../secret.txt", "/etc/passwd", "C:/Windows/x", "a & calc.exe", "e2e/x;rm", "" } do
			expect(open({ file = bad })).toBe(400)
		end
		expect(#opened).toBe(1)
	end)

	test("save-spec writes a recording as a new spec in the e2e folder, never over a file", function()
		local root = ".playthrough/work/test-serve-save"
		if fs.isDir(root) then
			fs.removeDir(root)
		end
		local saving = table.clone(settings)
		saving.run = { specs = `{root}/tests/e2e`, ignore = {} }
		saving.runtime = `{root}/DevPackages/Playthrough`
		local handler = server.handler(saving, { version = "1", onResult = function() end })
		local source = 'local Playthrough = require("../DevPackages/Playthrough")\nreturn 1\n'
		local function save(body: any): (number, any)
			return call(handler, "POST", "/api/save-spec", serde.encode("json", body))
		end
		local status, saved = save({ source = source, name = "a shop visit" })
		expect(status).toBe(200)
		expect(saved.file).toBe(`{root}/tests/e2e/AShopVisit.e2e.luau`)
		expect(fs.readFile(saved.file)).toBe('local Playthrough = require("../../DevPackages/Playthrough")\nreturn 1\n')
		local _, again = save({ source = "-- second", name = "a shop visit" })
		expect(again.file).toBe(`{root}/tests/e2e/AShopVisit2.e2e.luau`)
		expect(fs.readFile(saved.file)).toMatch("return 1") -- the first is left as it was
		local _, unnamed = save({ source = "-- third", name = "../../x" })
		expect(unnamed.file).toBe(`{root}/tests/e2e/X.e2e.luau`)
		local _, default = save({ source = "-- fourth" })
		expect(default.file).toBe(`{root}/tests/e2e/Recorded.e2e.luau`)
		-- A name taken a hundred times over is refused rather than written over.
		fs.writeFile(`{root}/tests/e2e/Full.e2e.luau`, "")
		for index = 2, 99 do
			fs.writeFile(`{root}/tests/e2e/Full{index}.e2e.luau`, "")
		end
		local full, taken = save({ source = "-- fifth", name = "full" })
		expect(full).toBe(500)
		expect(taken.error).toBe(
			`{root}/tests/e2e already has Full.e2e.luau to Full99.e2e.luau; give the recording another name`
		)
		expect((save({ name = "x" }))).toBe(400)
		expect((save({ source = string.rep("x", server.MAX_SPEC + 1) }))).toBe(400)
		expect((call(handler, "POST", "/api/save-spec", serde.encode("json", { source = "x" }), { headers = {} }))).toBe(
			403
		)

		-- An e2e folder outside the project is refused.
		local outside = table.clone(saving)
		outside.run = { specs = "../elsewhere", ignore = {} }
		local refusing = server.handler(outside, { version = "1", onResult = function() end })
		local refused, problem = call(refusing, "POST", "/api/save-spec", serde.encode("json", { source = "x" }))
		expect(refused).toBe(500)
		expect(problem.error).toMatch("not a plain path inside the project")
		expect(fs.isDir("../elsewhere")).toBe(false)
		fs.removeDir(root)
	end)

	test("finish, changes and coverage reach their hooks", function()
		local finished: number? = nil
		local hooked = server.handler(settings, {
			version = "1",
			onResult = function() end,
			onFinish = function(seconds)
				finished = seconds
				return "playthrough-report/index.html"
			end,
			changes = function(since)
				return { version = since + 1, files = { "src/A.luau" } }
			end,
			coverage = function()
				return { files = { { file = "src/A.luau", percent = 50 } } }
			end,
		})
		local status, body = call(hooked, "POST", "/api/finish", serde.encode("json", { seconds = 12 }))
		expect(status).toBe(200)
		expect(body.report).toBe("playthrough-report/index.html")
		expect(finished).toBe(12)
		local _, changes = call(hooked, "GET", "/api/changes", nil, { query = { since = "4" } })
		expect(changes).toEqual({ version = 5, files = { "src/A.luau" } })
		local _, coverage = call(hooked, "GET", "/api/coverage")
		expect(coverage.files[1].percent).toBe(50)
		-- Without the hooks, the routes say so rather than fail.
		expect((call(handle, "GET", "/api/changes"))).toBe(404)
		expect((call(handle, "POST", "/api/open", serde.encode("json", { file = "a.luau" })))).toBe(404)
		expect((call(handle, "POST", "/api/show-report", "{}"))).toBe(404)
	end)

	test("the watcher numbers each change and hands back what changed since", function()
		local folder = ".playthrough/work/test-watch"
		if fs.isDir(folder) then
			fs.removeDir(folder)
		end
		fs.writeDir(folder)
		fs.writeFile(`{folder}/a.luau`, "return 1")
		local watcher = watch.new({ folder })
		expect(watcher.scan()).toEqual({})
		fs.writeFile(`{folder}/b.luau`, "return 2")
		expect(watcher.scan()).toEqual({ `{folder}/b.luau` })
		fs.removeFile(`{folder}/a.luau`)
		watcher.scan()
		expect(watcher.version()).toBe(2)
		expect(watcher.changes(0, 0)).toEqual({ version = 2, files = { `{folder}/b.luau`, `{folder}/a.luau` } })
		expect(watcher.changes(1, 0).files).toEqual({ `{folder}/a.luau` })
		-- A version from before serve restarted starts the plugin over.
		expect(watcher.changes(99, 0)).toEqual({ version = 2, files = {} })
		-- Asked for changes after the current version, it waits for one, then answers with none.
		local started = os.clock()
		expect(watcher.changes(2, 0.3)).toEqual({ version = 2, files = {} })
		expect(os.clock() - started >= 0.25).toBe(true)
		-- Only the last KEEP changes are remembered.
		local keep = watch.KEEP
		watch.KEEP = 1
		fs.writeFile(`{folder}/c.luau`, "return 3")
		fs.writeFile(`{folder}/d.luau`, "return 4")
		watcher.scan()
		watch.KEEP = keep
		expect(watcher.changes(2, 0).files).toEqual({ `{folder}/d.luau` })
		fs.removeDir(folder)
	end)

	test("diff names files changed, added and gone", function()
		expect(watch.diff({ a = 1, b = 1, c = 1 }, { a = 1, b = 2, d = 1 })).toEqual({ "b", "c", "d" })
	end)
end)
