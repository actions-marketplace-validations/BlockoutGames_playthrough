--!strict
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local config = require("../../../packages/cli/src/config/config")
local options = require("../../../packages/cli/src/config/options")
local showConfig = require("../../../packages/cli/src/commands/showConfig")
local test, expect = Playthrough.test, Playthrough.expect

local function load(decoded: any, env: any?): ({ [string]: any }, { [string]: string })
	local settings = options.defaults()
	local sources = {}
	options.apply(decoded, "playthrough.toml", settings, sources)
	options.applyEnv(env or {}, settings, sources)
	return settings, sources
end

local function failure(decoded: any, env: any?): string
	local ok, problem = pcall(load, decoded, env)
	expect(ok).toBe(false)
	return tostring(problem)
end

return Playthrough.spec(function()
	test("the defaults fill every section", function()
		local settings = options.defaults()
		expect(settings.project).toBe("default.project.json")
		expect(settings.studio.workers).toBe(1)
		expect(settings.unit.specs).toBe("tests/unit")
		expect(settings.coverage.include).toEqual({ "src" })
		expect(settings.report.folder).toBe(".playthrough")
		expect(settings.terminal.reporter).toBe("list")
		expect(settings.studio.path).toBe(nil)
	end)

	test("the defaults are copies, never shared", function()
		options.defaults().coverage.include[1] = "changed"
		expect(options.defaults().coverage.include).toEqual({ "src" })
	end)

	test("sections and top-level keys are applied and their source kept", function()
		local settings, sources = load({ builder = "argon", run = { order = "random" }, studio = { workers = 3 } })
		expect(settings.builder).toBe("argon")
		expect(settings.studio.workers).toBe(3)
		expect(settings.run.order).toBe("random")
		expect(settings.run.timeout).toBe(300)
		expect(sources["studio.workers"]).toBe("playthrough.toml")
		expect(sources["run.timeout"]).toBe(nil)
	end)

	test("bad values say which setting and why", function()
		expect(failure({ studio = { workers = 0 } })).toContain("[studio] workers must be at least 1")
		expect(failure({ studio = { workers = 1.5 } })).toContain("whole number")
		expect(failure({ studio = { workers = 9 } })).toContain("[studio] workers must be at most 8")
		expect(failure({ coverage = { include = "src" } })).toContain("[coverage] include must be a list")
		expect(failure({ coverage = { include = { 1 } } })).toContain("must be a list of strings")
		expect(failure({ terminal = { reporter = "fancy" } })).toContain("must be one of list, dots")
		expect(failure({ coverage = { formats = { "pdf" } } })).toContain("can only hold html")
		expect(failure({ coverage = { watermarks = { 90, 10 } } })).toContain("low then high")
		expect(failure({ run = { colour = 1 } })).toContain("unknown setting [run] colour")
		expect(failure({ nonsense = true })).toContain("unknown setting nonsense")
	end)

	test("keys from before the sections point to where they went", function()
		expect(failure({ timeout = 60 })).toContain("timeout moved to [run] timeout")
		expect(failure({ coverage = { "src" } })).toContain("put this under [coverage] include")
		expect(failure({ report = "out" })).toContain("[report] folder")
	end)

	test("Studio's settings moved from [run] to [studio], in the file and the environment", function()
		expect(failure({ run = { workers = 2 } })).toContain("[run] workers moved to [studio] workers")
		expect(failure({ run = { studio = "x" } })).toContain("[run] studio moved to [studio] path")
		expect(failure({}, { PLAYTHROUGH_RUN_KEEP_LOGS = "true" })).toContain(
			"PLAYTHROUGH_RUN_KEEP_LOGS moved to [studio] keepLogs: set PLAYTHROUGH_STUDIO_KEEP_LOGS instead"
		)
		local settings = options.defaults()
		expect(settings.integration.specs).toBe("tests/integration")
		expect(settings.integration.isolate).toBe(false)
		expect(settings.coverage.enabled).toBe(false)
	end)

	test("the environment overrides the file", function()
		local settings, sources = load({ studio = { workers = 2 } }, {
			PLAYTHROUGH_STUDIO_WORKERS = "4",
			PLAYTHROUGH_RUN_MAX_FAILURES = "3",
			PLAYTHROUGH_CI_FORBID_ONLY = "false",
			PLAYTHROUGH_COVERAGE_ENABLED = "yes",
			PLAYTHROUGH_COVERAGE_INCLUDE = "src, lib",
			PLAYTHROUGH_BUILDER = "argon",
		})
		expect(settings.studio.workers).toBe(4)
		expect(settings.run.maxFailures).toBe(3)
		expect(settings.ci.forbidOnly).toBe(false)
		expect(settings.coverage.enabled).toBe(true)
		expect(settings.coverage.include).toEqual({ "src", "lib" })
		expect(settings.builder).toBe("argon")
		expect(sources["studio.workers"]).toBe("PLAYTHROUGH_STUDIO_WORKERS")
		expect(failure({}, { PLAYTHROUGH_STUDIO_WORKERS = "many" })).toContain(
			"PLAYTHROUGH_STUDIO_WORKERS must be a number"
		)
		expect(failure({}, { PLAYTHROUGH_CI_FORBID_ONLY = "maybe" })).toContain(
			"PLAYTHROUGH_CI_FORBID_ONLY must be true or false"
		)
	end)

	test("environment names are snake case", function()
		expect(options.envName("run", "maxFailures")).toBe("PLAYTHROUGH_RUN_MAX_FAILURES")
		expect(options.envName("", "project")).toBe("PLAYTHROUGH_PROJECT")
	end)

	test("the schema has a section object per section, closed to unknown keys", function()
		local schema = options.schema()
		expect(schema.additionalProperties).toBe(false)
		expect(schema.properties.run.additionalProperties).toBe(false)
		expect(schema.properties.studio.properties.workers.type).toBe("integer")
		expect(schema.properties.terminal.properties.reporter.enum).toEqual({ "list", "dots", "summary", "quiet" })
		expect(schema.properties.builder.default).toBe("rojo")
	end)

	test("the VS Code schema is the one the table makes (lune run schema writes it)", function()
		local committed = serde.decode("json", fs.readFile("packages/vscode/schemas/playthrough.schema.json"))
		expect(committed).toEqual(serde.decode("json", serde.encode("json", options.schema())))
	end)

	test("playthrough config shows each setting and where it came from", function()
		local settings = config.defaults()
		settings.studio.workers = 4
		settings.sources["studio.workers"] = "PLAYTHROUGH_STUDIO_WORKERS"
		local text = (showConfig :: any).text(settings)
		expect(text).toContain("[run]")
		expect(text).toMatch("workers = 4%s+# PLAYTHROUGH_STUDIO_WORKERS")
		expect(text).toMatch('specs = "tests/e2e"%s+# default')
		expect(text).toContain("# path (not set)")
	end)

	test("the docs' table of settings is the one the table makes (lune run schema writes it)", function()
		local docs = fs.readFile("docs/reference/configuration.md")
		expect(docs).toContain(options.markdown())
	end)

	test("init's template sets nothing and parses as TOML", function()
		local template = options.template()
		expect(template).toContain("playthrough config")
		expect(serde.decode("toml", template)).toEqual({})
	end)
end)
