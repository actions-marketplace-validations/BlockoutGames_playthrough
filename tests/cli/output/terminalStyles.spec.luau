--!strict
local Playthrough = require("../../../packages/runtime/src")
local terminal = require("../../../packages/cli/src/output/terminal")
local test, expect = Playthrough.test, Playthrough.expect

local DEFAULTS = { reporter = "list", color = "auto", slow = 5, logs = "on-failure" }

local function style(changes: { [string]: any })
	local chosen = table.clone(DEFAULTS) :: any
	chosen.color = "never"
	for key, value in changes do
		chosen[key] = value
	end
	terminal.configure(chosen)
end

local function result(): terminal.FileResult
	return {
		file = "Shop.spec.luau",
		seconds = 9,
		logs = {},
		tests = {
			{ name = "buys", status = "passed", seconds = 0.1, steps = {}, logs = {} },
			{
				name = "slow buy",
				status = "passed",
				seconds = 7,
				steps = {},
				logs = { { level = "info", source = "server", message = "hello", at = 0 } },
			},
			{ name = "refunds", status = "failed", seconds = 0.2, error = "nope", steps = {}, logs = {} },
		},
	} :: any
end

-- A file that did not run, with an error the game logged as it loaded.
local function broken(): terminal.FileResult
	return {
		file = "Broken.spec.luau",
		seconds = 0,
		tests = {},
		error = "the spec failed to load",
		logs = { { level = "error", source = "server", message = "Script error", at = 0 } },
	} :: any
end

return Playthrough.spec(function()
	test.afterEach(function()
		terminal.configure(DEFAULTS)
	end)

	test("list prints a line per test and marks slow ones", function()
		style({})
		local text = terminal.fileLine(result())
		expect(text).toContain("buys")
		expect(text).toMatch("slow buy %(7%.0s%) slow")
		expect(text).never.toContain("hello")
	end)

	test("dots prints a character per test", function()
		style({ reporter = "dots" })
		expect(terminal.fileLine(result())).toBe("  ··✗")
		expect(terminal.fileLine(broken())).toBe("  ✗")
	end)

	test("a file that did not run is marked, and its summary shows the game's errors unless logs = never", function()
		style({})
		expect(terminal.fileLine(broken())).toBe("  ✗ Broken.spec.luau (did not run)")
		local text = terminal.summary({ broken() }, 1)
		expect(text).toContain("Game errors:")
		expect(text).toContain("[server] Script error")
		style({ logs = "never" })
		expect(terminal.summary({ broken() }, 1)).never.toContain("Game errors:")
	end)

	test("summary and quiet print nothing per file; quiet leaves only the totals", function()
		style({ reporter = "summary" })
		expect(terminal.fileLine(result())).toBe("")
		expect(terminal.summary({ result() }, 1)).toContain("refunds")
		style({ reporter = "quiet" })
		local text = terminal.summary({ result() }, 1)
		expect(text).never.toContain("refunds")
		expect(text).toContain("2 passed, 1 failed")
	end)

	test("logs = always prints each test's logs; slow = 0 never marks", function()
		style({ logs = "always", slow = 0 })
		local text = terminal.fileLine(result())
		expect(text).toContain("[info] [server] hello")
		expect(text).never.toMatch("%) slow")
	end)
end)
