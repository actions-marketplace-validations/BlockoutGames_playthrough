--!strict
-- The unit runner (packages/cli/src/unit/run.luau) over spec files written to disk: what it says
-- of a file that is not a spec, retries, the failure limit, timeouts and stages.
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local unit = require("../../../packages/cli/src/unit/run")
local test, expect = Playthrough.test, Playthrough.expect

local ROOT = "build/run-fixture"
local HEAD = 'local P = require("../../packages/runtime/src")\n'

local FILES: { [string]: string } = {
	["BodyFails.spec.luau"] = HEAD .. 'return P.spec(function() error("broken body", 0) end)',
	["TestEZFails.spec.luau"] = 'return function() error("broken describe", 0) end',
	["NotASpec.spec.luau"] = "return 42",
	["Fails.spec.luau"] = HEAD .. 'return P.spec(function() P.test("fails", function() error("no", 0) end) end)',
	["Slow.spec.luau"] = HEAD
		.. 'return P.spec(function() P.test("hangs", { timeout = 0.05 }, function() task.wait(5) end) end)',
	["Backstage.spec.luau"] = HEAD
		.. 'return P.spec(function() P.test("has a stage", function() P.expect(P.backstage().game.ClassName).toBe("DataModel") end) end)',
}

FILES["Greet.luau"] = 'return { hello = function(name) return "hi " .. name end }'
FILES["Name.luau"] = 'return "Bob"'
FILES["Reads.luau"] = "return function() return Answer end"
FILES["Mocks.spec.luau"] = HEAD
	.. table.concat({
		"return P.spec(function()",
		'\tP.test("mocks and stubs", function()',
		'\t\tlocal greet = P.mock("build/run-fixture/Greet.luau")',
		'\t\tP.mock("build/run-fixture/Name.luau", "Ann")',
		'\t\tP.stubGlobal("Answer", 42)',
		'\t\tP.expect(require("./Reads")()).toBe(42)',
		'\t\tP.expect(require("./Name")).toBe("Ann")',
		'\t\tP.expect(greet.hello("x")).toBeNil()',
		"\tend)",
		"end)",
	}, "\n")

local function make()
	if fs.isDir(ROOT) then
		fs.removeDir(ROOT)
	end
	fs.writeDir(ROOT)
	for name, source in FILES do
		fs.writeFile(`{ROOT}/{name}`, source)
	end
end

local function run(names: { string }, options: { [string]: any }?, onFile: ((any) -> ())?): { any }
	make()
	local specs = {}
	for _, name in names do
		table.insert(specs, { file = `{ROOT}/{name}`, path = {} })
	end
	local given: any = table.clone(options or {})
	given.runtime = "packages/runtime/src"
	return unit.run(specs :: any, given, onFile)
end

return Playthrough.spec(function()
	test("names why a file gave no tests: its body failed, or it is not a spec", function()
		local results = run({ "BodyFails.spec.luau", "TestEZFails.spec.luau", "NotASpec.spec.luau" })
		expect(results[1].error).toBe("the spec body failed: broken body")
		expect(results[2].error).toBe("the spec body failed: broken describe")
		expect(results[3].error).toBe("the spec module does not return Playthrough.spec(...)")
	end)

	test("runs a failed file again as many times as retries says, telling onRetry and onFile", function()
		local retried, finished = {}, {}
		local results = run({ "Fails.spec.luau" }, {
			retries = 2,
			onRetry = function(file: string, attempt: number, total: number)
				table.insert(retried, { file, attempt, total } :: { any })
			end,
		}, function(result: any)
			table.insert(finished, result.file)
		end)
		expect(results[1].tests[1].status).toBe("failed")
		expect(retried).toEqual({
			{ `{ROOT}/Fails.spec.luau`, 2, 3 } :: { any },
			{ `{ROOT}/Fails.spec.luau`, 3, 3 } :: { any },
		})
		expect(finished).toEqual({ `{ROOT}/Fails.spec.luau` })
	end)

	test("starts no more files once maxFailures tests have failed", function()
		local results = run({ "Fails.spec.luau", "Fails.spec.luau" }, { maxFailures = 1 })
		expect(#results).toBe(1)
	end)

	test("fails a test that runs past its timeout, and gives specs Playthrough.backstage", function()
		local results = run({ "Slow.spec.luau", "Backstage.spec.luau" })
		expect(results[1].tests[1].status).toBe("failed")
		expect(results[2].tests[1].status).toBe("passed")
	end)

	test("gives specs Playthrough.mock and stubGlobal over the run's own modules", function()
		local results = run({ "Mocks.spec.luau" })
		expect(results[1].tests[1].error).toBeNil()
		expect(results[1].tests[1].status).toBe("passed")
	end)
end)
