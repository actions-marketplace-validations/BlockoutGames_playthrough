--!strict
-- Runs a module's candidate calls and says what each did. The calls go into a probe spec that
-- the unit runner runs (so the module loads as a generated spec will load it: same requires,
-- runtime, timers and mocks), with the module instrumented for coverage and with mutate's loop
-- ticks. Nothing is written to disk: the probe spec and the instrumented module are sources the
-- loader reads in place of files.
--
-- Each call is watched: what it returned or the error it raised, the arguments and subject it
-- changed in place, the coverage counters it moved, and the calls it made to Lune's fs, process,
-- net and stdio, which are mocks (they return nil), so exploring never touches the machine. A
-- call that loops too long is stopped and counted as hung; one that waits past the probe's
-- timeout is hung too.

local Protocol = require("../../../../runtime/src/Shared/Protocol")
local sourcemap = require("../../unit/sourcemap")
local instrument = require("../../coverage/instrument")
local lexer = require("../../coverage/instrument/lexer")
local literal = require("./literal")
local mutants = require("../../mutate/mutants")
local paths = require("../../util/paths")
local spec = require("../spec")
local trace = require("./trace")
local unit = require("../../unit/run")

local sandbox = {}

-- Lune's libraries that reach the machine, and the local a spec mocks each as.
sandbox.FENCES = { "@lune/fs", "@lune/process", "@lune/net", "@lune/stdio" }

local HUNG = "playthrough: stopped, a loop ran too long"
local PROBE = "__PTprobe"
local FENCE = "__PTfence"
local PROXY = "__PTproxy"
local MODULE = "__PTmodule"
local LOOP_BUDGET = 1e6 -- loop ticks a call may take
local TIMEOUT = 2 -- seconds a probe test may wait

-- A call to try: `setup` lines run first (building a subject), then `target(args...)`.
export type Candidate = {
	member: string,
	setup: { string },
	target: string, -- "Shop.price" or "shop:buy"
	args: { string }, -- each argument's code
	subject: string?, -- the local the call may change ("shop")
	label: string?, -- what is special about the arguments, for the test's name
	names: { string }?, -- each argument's parameter name
	values: { [number]: any }?, -- arguments known as plain values, which the search may change
	learn: { [number]: Learner }?, -- arguments passed as recording proxies: the call only teaches
	after: string?, -- the call the setup makes first, for the test's name
	alone: string?, -- following another call: the code of this call alone, to tell what the other changed
	boundary: string?, -- changed to a number the source holds: the path of the call it came from
	seed: boolean?, -- written whatever it covers
	edge: boolean?, -- an edge case of a seed: a crash is a finding, as a seed's is
}

-- What a recording proxy learns, kept from one call to the next.
export type Learner = { node: trace.Node, state: trace.State }

-- A function of the module or of an object a call returned.
export type Method = { name: string, own: boolean, arity: number, vararg: boolean }

export type IoCall = { library: string, name: string, args: { n: number, [number]: any } }
-- A call to a mock of an argument's (an interface's mocked functions): `owner._send(...)`.
export type MockCall = { holder: string, name: string, args: { n: number, [number]: any } }
export type Observation = {
	ok: boolean,
	values: { n: number, [number]: any }, -- what it returned, copied
	error: string?, -- the error, without its file:line prefix
	raw: any?, -- the error value as raised, when it was not a string
	crash: boolean, -- a runtime error of Luau itself: attempt to index nil, ...
	hung: boolean,
	changed: { [number]: any }, -- arguments changed in place: index -> the value after, copied
	subject: any?, -- the subject after, copied, when the call changed it
	subjectChanged: boolean,
	hits: { [number]: number }, -- coverage counters the call moved: key -> times
	io: { IoCall },
	calls: { MockCall }?, -- calls to the mocks the arguments hold
	output: { { kind: string, text: string } }?, -- the stage's whole output, when the call added to it
	advance: string?, -- the line that ran the waits and delays the call started (`stage:advance(3)`)
	setup: string?, -- why the setup failed; nothing else is set then
	methods: { Method }?, -- the functions of the table it returned
}

export type Context = {
	file: string, -- the module, from the project root
	alias: string,
	specFile: string, -- where the spec goes: requires are relative to it
	runtime: string,
	runtimeFiles: { [string]: string }?,
	tree: sourcemap.Tree?,
	treeProblem: string?,
	instrumented: instrument.Result,
	backstage: boolean?, -- the module needs the engine: each test makes a Playthrough.backstage and requires it there
	stubs: { string }?, -- on a stage, the engine methods stubbed before the module loads (stage:stub lines)
	timers: boolean?, -- the module reads the clock or waits: each test makes the timers fake
	shifted: boolean?, -- fake os.time starts later than the spec's, to find what reads the time
}

-- Luau's own errors, which say the code broke rather than refused.
local CRASHES = {
	"^attempt to ",
	"^invalid argument #",
	"^missing argument #",
	"^bad argument #",
	"stack overflow",
	"^table index is ",
	"^invalid 'for'",
	"^malformed pattern",
	"^invalid capture",
	"^invalid pattern capture",
	"^unfinished capture",
	"^string length overflow",
}

-- An error's message without the "file:line: " Luau puts in front.
function sandbox.message(problem: any): string?
	if type(problem) == "table" and type(problem.message) == "string" then
		return problem.message
	elseif type(problem) ~= "string" then
		return nil
	end
	return (string.gsub(problem, "^[^\n]-:%d+: ", "", 1))
end

function sandbox.isCrash(message: string): boolean
	for _, pattern in CRASHES do
		if string.find(message, pattern) then
			return true
		end
	end
	return false
end

-- The class of a stage's Instance (an opaque table), or nil.
local function className(value: any): string?
	local ok, class = pcall(function()
		return value.ClassName
	end)
	return if ok and type(class) == "string" then class else nil
end

-- A deep copy of the raw fields, without metatables (a recording proxy copies empty); a table met
-- twice is copied once. A stage's Instance copies as `expect.any("Instance")` that knows its class
-- and full name.
local function deepCopy(value: any, seen: { [any]: any }?): any
	if type(value) ~= "table" then
		return value
	elseif type(getmetatable(value)) == "string" and className(value) then
		local instance = literal.raw('expect.any("Instance")')
		instance.className, instance.fullName = className(value), value:GetFullName()
		return instance
	end
	local done = seen or {}
	if done[value] then
		return done[value]
	end
	local out = {}
	done[value] = out
	for key, item in next, value do
		out[deepCopy(key, done)] = deepCopy(item, done)
	end
	return out
end

-- Whether two copies hold the same values (NaN equal to itself).
local function same(a: any, b: any, seen: { [any]: any }?): boolean
	if a == b or (a ~= a and b ~= b) then
		return true
	elseif type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	local pairsSeen = seen or {}
	if pairsSeen[a] == b then
		return true
	end
	pairsSeen[a] = b
	for key, item in next, a do
		if not same(item, rawget(b, key), pairsSeen) then
			return false
		end
	end
	for key in next, b do
		if rawget(a, key) == nil then
			return false
		end
	end
	return true
end
sandbox.same = same

-- `value` with each part that differs in `other` (the same call's, the clock moved) as a check of
-- its type: what reads the time is not the same each run.
function sandbox.loosen(value: any, other: any): any
	if same(value, other) or (type(value) == "function" and type(other) == "function") then
		return value
	elseif type(value) == "table" and type(other) == "table" and getmetatable(value) == nil then
		local out = {}
		for key, item in value do
			out[key] = sandbox.loosen(item, other[key])
		end
		return out
	end
	return literal.raw(`expect.any("{typeof(value)}")`)
end

-- What a call did, as text that tells two calls apart: its error, what it returned and what it
-- changed (an object that holds itself writes as `?`, so only whether it changed).
function sandbox.outcome(observation: Observation): string
	return table.concat({
		observation.setup or "",
		observation.error or "",
		literal.write(observation.values) or "?",
		literal.write(observation.changed) or "?",
		literal.write(observation.output) or "",
		literal.write(observation.calls, { matchers = true }) or "?",
		if observation.subjectChanged then literal.write(observation.subject) or "?" else "",
	}, "\0")
end

local ENGINE =
	{ game = true, workspace = true, script = true, Instance = true, Enum = true, DateTime = true, plugin = true }

-- Whether a module's code names the engine's globals (game, workspace, script, Instance, ...).
function sandbox.needsBackstage(source: string): boolean
	local previous = ""
	for _, token in lexer.tokenize(source) do
		if token.kind == "name" and ENGINE[token.value] and previous ~= "." and previous ~= ":" then
			return true
		end
		previous = token.value
	end
	return false
end

-- A module that reads the clock or waits gets fake timers, its os.time counting from 0.
sandbox.TIMERS = { "Playthrough.timers.useFake()", "Playthrough.timers.setSystemTime(0)" }

local CLOCKS = { clock = true, time = true, date = true, delay = true, wait = true, defer = true, spawn = true }

-- Whether a module's code reads the clock or waits (os.clock, os.time, task.delay, ...).
function sandbox.needsTimers(source: string): boolean
	local tokens = lexer.tokenize(source)
	for index, token in tokens do
		local owner = tokens[index - 2]
		if
			owner
			and (owner.value == "os" or owner.value == "task")
			and tokens[index - 1].value == "."
			and CLOCKS[token.value]
		then
			return true
		end
	end
	return false
end

-- A backstage test's setup: a new stage, the stubs, then the module required in it.
function sandbox.backstageSetup(context: Context): { string }
	local lines = { "stage = Playthrough.backstage()" }
	local stubs: { string } = context.stubs or {}
	table.move(stubs, 1, #stubs, 2, lines)
	table.insert(lines, `{context.alias} = stage:require("{context.file}")`)
	return lines
end

-- The probe spec: one test per candidate, each handing its call to the probe.
local function probeSource(context: Context, candidates: { Candidate }): string
	local lines = {
		"--!nocheck",
		`local Playthrough = require("{spec.requirePath(context.specFile, context.runtime)}")`,
	}
	local fences = {}
	for index, library in sandbox.FENCES do
		table.insert(lines, `local fence{index} = Playthrough.mock("{library}")`)
		table.insert(fences, `["{library}"] = fence{index}`)
	end
	table.insert(lines, `_G.{FENCE}(Playthrough.mocked, \{ {table.concat(fences, ", ")} })`)
	if context.backstage then
		table.insert(lines, `local stage, {context.alias}`)
		table.insert(lines, `return Playthrough.spec(\{ timeout = {TIMEOUT} }, function()`)
		table.insert(lines, "Playthrough.test.beforeEach(function()")
		for _, line in sandbox.backstageSetup(context) do
			table.insert(lines, line)
		end
		table.insert(lines, `_G.{MODULE}({context.alias})`)
		table.insert(lines, "end)")
		table.insert(lines, 'Playthrough.test("module", function() end)') -- loads it with no call
	else
		table.insert(
			lines,
			`local {context.alias} = require("{spec.requirePath(context.specFile, spec.moduleTarget(context.file))}")`
		)
		table.insert(lines, `_G.{MODULE}({context.alias})`)
		table.insert(lines, `return Playthrough.spec(\{ timeout = {TIMEOUT} }, function()`)
	end
	for index, candidate in candidates do
		table.insert(lines, `Playthrough.test("{index}", function()`)
		if context.timers then
			table.insert(lines, sandbox.TIMERS[1])
			table.insert(lines, if context.shifted then "Playthrough.timers.setSystemTime(1000)" else sandbox.TIMERS[2])
		end
		for _, line in candidate.setup do
			table.insert(lines, line)
		end
		local shown = table.clone(candidate.args)
		for at in candidate.learn or ({} :: { [number]: Learner }) do
			shown[at] = `_G.{PROXY}({index}, {at})`
		end
		local args = table.concat(shown, ", ")
		local mocks = {}
		for _, line in candidate.setup do
			local name = string.match(line, "^local ([%a_][%w_]*) = Playthrough%.mock%({")
			if name then
				table.insert(mocks, `{name} = {name}`)
			end
		end
		local stage = if context.backstage then "stage" elseif context.timers then "Playthrough.timers" else "nil"
		table.insert(
			lines,
			`_G.{PROBE}({index}, table.pack({args}), function(...) return {candidate.target}(...) end, `
				.. `{candidate.subject or "nil"}, {stage}, \{ {table.concat(mocks, ", ")} })`
		)
		table.insert(lines, "end)")
	end
	table.insert(lines, "end)")
	return table.concat(lines, "\n")
end

export type Run = {
	observations: { [number]: Observation },
	hits: Protocol.Coverage, -- the whole run's coverage counters
	module: any, -- what the module returned
}

-- The functions of a table (its own, and its class's through __index), by name; none starting with _.
function sandbox.methods(value: any): { Method }
	local out: { Method } = {}
	local seen = {}
	local function scan(from: any, own: boolean)
		if type(from) ~= "table" then
			return
		end
		for name, fn in next, from do
			if
				type(name) == "string"
				and type(fn) == "function"
				and string.sub(name, 1, 1) ~= "_"
				and not seen[name]
			then
				seen[name] = true
				local arity, vararg = debug.info(fn, "a")
				table.insert(out, { name = name, own = own, arity = arity, vararg = vararg })
			end
		end
	end
	scan(value, true)
	local meta = getmetatable(value)
	scan(if type(meta) == "table" then rawget(meta, "__index") else nil, false)
	table.sort(out, function(a, b)
		return a.name < b.name
	end)
	return out
end

-- A run's _G with loop ticks that stop a loop after LOOP_BUDGET of them, and what restarts the count.
-- The thread that ran too long stays stopped at each tick after, so a loop that catches the error
-- (`while true do pcall(work) end`) cannot start over; the next test runs on a thread of its own.
function sandbox.globals(): ({ [any]: any }, () -> ())
	local ticks = 0
	local stopped: thread? = nil
	local globals: { [any]: any } = {
		[mutants.TICK] = function()
			ticks += 1
			if ticks > LOOP_BUDGET or stopped == coroutine.running() then
				ticks, stopped = 0, coroutine.running()
				error(HUNG, 0)
			end
		end,
	}
	return globals, function()
		ticks, stopped = 0, nil
	end
end

-- Runs spec `text` at the spec's place, with the module instrumented and ticking, in `globals`
-- (from sandbox.globals). Returns the file's result.
function sandbox.runSpec(context: Context, text: string, globals: { [any]: any }): Protocol.FileResult
	local quiet = function() end
	local results = unit.run(
		{ { file = context.specFile, path = paths.segments((string.gsub(context.specFile, "%.luau$", ""))) } },
		{
			runtime = context.runtime,
			runtimeFiles = context.runtimeFiles,
			tree = context.tree,
			treeProblem = context.treeProblem,
			globals = globals,
			environment = { print = quiet, warn = quiet },
			replace = {
				[context.specFile] = text,
				[context.file] = mutants.baseline(context.instrumented.source),
			},
		}
	)
	return results[1]
end

-- Runs the candidates once and watches each.
local function runOnce(context: Context, candidates: { Candidate }): Run
	local observations: { [number]: Observation } = {}
	local globals, restart = sandbox.globals()
	local mocked: (any) -> any = nil :: any -- Playthrough.mocked, which the probe spec hands over first
	local fences: { [string]: any } = {}
	globals[FENCE] = function(lookup: (any) -> any, libraries: { [string]: any })
		mocked, fences = lookup, libraries
	end
	local module: any = nil
	globals[MODULE] = function(value: any)
		module = value
	end
	globals[PROXY] = function(index: number, at: number): any
		local learner = (candidates[index].learn :: { [number]: Learner })[at]
		learner.state.last = nil
		return trace.proxy(learner.node, learner.state)
	end
	-- Each fenced function's calls so far.
	local function ioCounts(): { [any]: number }
		local counts = {}
		for _, library in fences do
			for _, fn in library do
				local object = if type(fn) == "function" then mocked(fn) else nil
				if object then
					counts[fn] = #object.mock.calls
				end
			end
		end
		return counts
	end
	local function counters(): { [number]: number }
		local all = globals[Protocol.COVERAGE_GLOBAL]
		return table.clone(all and all[context.file] or {})
	end
	globals[PROBE] = function(
		index: number,
		args: { n: number, [number]: any },
		call: (...any) -> ...any,
		subject: any,
		stage: any,
		mocks: { [string]: any }
	)
		-- The setup's tables of mocks (interfaces), each copied as its local's name, and their
		-- mocks' calls so far.
		local named, holders = {}, {}
		for holder, value in mocks do
			named[value] = literal.raw(holder)
			for key, fn in next, value do
				local object = mocked(fn)
				if object then
					table.insert(holders, { holder = holder, name = key, object = object, from = #object.mock.calls })
				end
			end
		end
		local function copy(value: any): any
			return deepCopy(value, table.clone(named))
		end
		local before, subjectBefore = copy(args), copy(subject)
		local isStage = stage and stage.output ~= nil -- else Playthrough.timers
		local printed = if isStage then #stage:output() else 0
		local ioBefore, hitsBefore = ioCounts(), counters()
		restart()
		local packed = table.pack(pcall(call, table.unpack(args, 1, args.n)))
		restart()
		local observation: Observation = {
			ok = packed[1] == true,
			values = { n = 0 },
			crash = false,
			hung = false,
			changed = {},
			subjectChanged = false,
			hits = {},
			io = {},
		}
		if observation.ok then
			local values = { n = packed.n - 1 }
			for at = 2, packed.n do
				values[at - 1] = copy(packed[at])
			end
			observation.values = values
			observation.methods = if type(packed[2]) == "table" then sandbox.methods(packed[2]) else nil
		else
			local problem = packed[2]
			observation.hung = problem == HUNG
			observation.error = sandbox.message(problem)
			observation.raw = if type(problem) == "string" then nil else copy(problem)
			observation.crash = observation.error ~= nil and sandbox.isCrash(observation.error)
			for _, learner in candidates[index].learn or ({} :: { [number]: Learner }) do
				trace.blame(learner.state, observation.error or "")
			end
		end
		-- Threads and delays the call started run before what it changed is read (30 seconds at most).
		local function pending(): boolean
			local stats = if isStage then stage:stats() else { threads = 0, timers = stage.pending() }
			return stats.threads + stats.timers > 0
		end
		local advanced = 0
		while stage and pending() and advanced < 30 do
			advanced += 1
			local ran = if isStage then pcall(stage.advance, stage, 1) else pcall(stage.advance, 1)
			if not ran then
				break -- a thread failed: the test fails where it advances, and is left out
			end
		end
		if advanced > 0 then
			observation.advance = if isStage
				then `stage:advance({advanced})`
				else `Playthrough.timers.advance({advanced})`
		end
		for _, each in holders do
			for number = each.from + 1, #each.object.mock.calls do
				local recorded = each.object.mock.calls[number]
				local passed = { n = recorded.n }
				for at = 1, recorded.n do
					passed[at] = copy(recorded[at])
				end
				observation.calls = observation.calls or {}
				table.insert(
					observation.calls :: { MockCall },
					{ holder = each.holder, name = each.name, args = passed }
				)
			end
		end
		for at = 1, args.n do
			local after = copy(args[at])
			if not same(before[at], after) then
				observation.changed[at] = after
			end
		end
		if subject ~= nil then
			local after = copy(subject)
			observation.subjectChanged = not same(subjectBefore, after)
			observation.subject = after
		end
		for key, count in counters() do
			if count ~= (hitsBefore[key] or 0) then
				observation.hits[key] = count - (hitsBefore[key] or 0)
			end
		end
		if isStage and #stage:output() > printed then
			observation.output = stage:output()
		end
		for name, library in fences do
			for fnName, fn in library do
				local object = if type(fn) == "function" then mocked(fn) else nil
				local calls = if object then object.mock.calls else {}
				for at = (ioBefore[fn] or 0) + 1, #calls do
					table.insert(observation.io, { library = name, name = fnName, args = copy(calls[at]) })
				end
			end
		end
		observations[index] = observation
	end
	local result = sandbox.runSpec(context, probeSource(context, candidates), globals)
	-- A test that failed before or without reaching the probe: its setup failed or it waited too long.
	for _, case in result.tests do
		local index = tonumber(case.name)
		if index and not observations[index] then
			local message = string.match(sandbox.message(case.error) or "it did not finish", "^[^\n]*") :: string
			local hung = string.find(message, "timed out after", 1, true) ~= nil or message == HUNG
			observations[index] = {
				ok = false,
				values = { n = 0 },
				crash = false,
				hung = hung,
				changed = {},
				subjectChanged = false,
				hits = {},
				io = {},
				setup = if hung then nil else message,
				error = if hung then message else nil,
			}
		end
	end
	if result.error then
		for index in candidates do
			observations[index] = observations[index]
				or {
					ok = false,
					values = { n = 0 },
					crash = false,
					hung = false,
					changed = {},
					subjectChanged = false,
					hits = {},
					io = {},
					setup = result.error,
				}
		end
	end
	return { observations = observations, hits = globals[Protocol.COVERAGE_GLOBAL] or {}, module = module }
end

-- Runs the candidates and watches each. On a stage, an engine method a call met with no stand-in
-- is stubbed (to return nothing) before the module loads, and the calls run again.
function sandbox.run(context: Context, candidates: { Candidate }): Run
	local result = runOnce(context, candidates)
	local stubs = context.stubs or {}
	while context.backstage do
		local added = false
		for _, observation in result.observations do
			local problem = observation.error or observation.setup or ""
			local class, method = string.match(problem, "(%w+):(%w+) has no stand%-in")
			local line = `stage:stub("{class}", "{method}", function() end)`
			if class and not table.find(stubs, line) then
				table.insert(stubs, line)
				added = true
			end
		end
		if not added then
			break
		end
		context.stubs = stubs
		result = runOnce(context, candidates)
	end
	return result
end

return sandbox
