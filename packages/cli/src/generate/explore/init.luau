--!strict
-- playthrough generate's default: tests from running the module. Each untested member is called
-- with arguments built from its types (generate/values.luau: an example, then each edge case), in
-- a sandbox (sandbox.luau); each call becomes a test that expects exactly what it did
-- (render.luau). Calls that crashed with a Luau error (attempt to index nil, ...) or never
-- finished are not written: they are findings. The spec is then run as written, twice; a test
-- that fails either time is dropped as unstable, until a run passes whole.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox: any = require("@lune/roblox")
local inspect = require("./inspect")
local sourcemap = require("../unit/sourcemap")
local instrument = require("../coverage/instrument")
local literal = require("@self/literal")
local measure = require("@self/measure")
local minimise = require("@self/minimise")
local render = require("@self/render")
local sandbox = require("@self/sandbox")
local search = require("@self/search")
local trace = require("@self/trace")
local discover = require("../specs/discover")
local paths = require("../util/paths")
local spec = require("./spec")
local values = require("./values")

local explore = {}

explore.BUDGET = 20 -- seconds of searching, after which only the calls already made are kept

local HEADER = "Characterises %s as it behaves today (playthrough generate). Review each expectation: "
	.. "one that looks wrong is a bug in the module; fix the module, then generate again."
local RUNS = 2 -- times the written spec must pass whole
local ROUNDS = 8 -- rounds a learning call goes on learning at most
local MAX_ROUNDS = 40 -- rounds of the search at most
explore.POOL = 400 -- calls in one round at most
local VARIANTS = 40 -- changed copies of one kept call at most
local VALID = 400 -- calls that ran and could be tests, kept for minimising at most
local PER_MEMBER = 12 -- calls kept for one member at most (its first is kept whatever the count)

export type Options = {
	runtime: string,
	runtimeFiles: { [string]: string }?,
	tree: sourcemap.Tree?,
	treeProblem: string?,
	existing: string?, -- the spec file's text, when there is one
	member: string?, -- only this member's tests
	specs: { discover.SpecFile }?, -- the unit specs that require the module, run to measure before and after
}

export type Plan = spec.Plan & {
	findings: { string }, -- calls that crashed or hung: maybe bugs in the module
	dropped: { string }, -- calls not written, and why
	before: measure.Score?, -- what the unit specs reach and catch before the tests are written
	after: measure.Score?, -- and after
	left: { measure.Left }?, -- what no test reaches after
	survivors: { measure.Survivor }?, -- mutants on lines the tests reach that no test catches, after
}

-- What a function's body does with a value that says it is a Player.
local PLAYER_USES =
	{ "%.UserId", "%.Character", "%.PlayerGui", "%.Backpack", "%.DisplayName", ":Kick%(", ":LoadCharacter%(" }

-- The source of the function that starts at `line`: down to the `end` at its indent.
local function body(lines: { string }, line: number): string
	local indent = string.match(lines[line], "^%s*") :: string
	local last = line + 1
	while last < #lines and not string.match(lines[last], `^{indent}end%f[^%w_]`) do
		last += 1
	end
	return table.concat(lines, "\n", line, last)
end

-- A class the engine can make, for a parameter typed as one: BasePart and the like cannot be.
local function creatable(name: string): boolean
	local ok, class = pcall(function()
		return roblox.getReflectionDatabase():GetClass(name)
	end)
	return ok and class ~= nil and not table.find(class.Tags, "NotCreatable") and not table.find(class.Tags, "Service")
end

-- The calls to try for one member: its example arguments, then each edge case of each parameter.
-- On a stage (`stage` given), a parameter that holds a Player (typed so, named player or plr, or
-- used as one in its body: `.UserId`, `:Kick`) is a player who joined, with a character when the
-- module reads one; one typed as a class the engine makes is a new instance of it.
local function seeds(
	member: inspect.Member,
	alias: string,
	report: inspect.Report,
	aliases: values.Aliases,
	stage: { lines: { string }, characters: boolean }?
): { sandbox.Candidate }
	local joined = 0
	local function join(setup: { string }): string
		joined += 1
		local name = if joined == 1 then "player" else `player{joined}`
		table.insert(setup, `local {name} = stage:join({joined})`)
		return name
	end
	local function standIn(param: inspect.Param, code: string, setup: { string }, text: string): string?
		local typed = if param.type then (values.optional(param.type)) else nil
		local unknown = code == "{} :: any" or code == "nil"
		local player = (typed == "Player" and aliases.Player == nil)
			or (unknown and (param.name == "plr" or string.match(param.name, "[pP]layer$")))
		for _, use in PLAYER_USES do
			player = player or (unknown and string.find(text, `%f[%w_]{param.name}{use}`) ~= nil)
		end
		if player then
			local name = join(setup)
			if (stage :: any).characters then
				table.insert(setup, `stage:spawn({name})`)
			end
			return name
		elseif typed == "Model" or (unknown and (param.name == "character" or param.name == "char")) then
			local name = if joined == 0 then "character" else `character{joined + 1}`
			table.insert(setup, `local {name} = stage:spawn({join(setup)})`)
			return name
		elseif typed and unknown and string.match(typed, "^%a+$") and creatable(typed) then
			return `Instance.new("{typed}")`
		end
		return nil
	end
	local function build(params: { inspect.Param }, text: string): ({ string }, { string })
		local args, extra = spec.arguments(params, aliases)
		local setup = {}
		for _, line in extra do
			if string.sub(line, 1, 2) ~= "--" then
				table.insert(setup, line) -- a callback that returns a value, written above the call
			end
		end
		for index, arg in args do
			args[index] = (if stage then standIn(params[index], arg, setup, text) else nil) or arg
			if args[index] == "{} :: any" then
				args[index] = "{}"
			end
		end
		return args, setup
	end
	local setup, target, subject = {}, `{alias}.{member.name}`, nil
	if member.kind == "method" then
		target = `{alias}:{member.name}`
		for _, other in report.members do
			if other.kind == "constructor" then
				local args, lines = build(other.params, if stage then body(stage.lines, other.line) else "")
				subject = spec.instanceName(alias)
				table.move(lines, 1, #lines, 1, setup)
				table.insert(setup, `local {subject} = {alias}.new({table.concat(args, ", ")})`)
				target = `{subject}:{member.name}`
				break
			end
		end
	end
	local args, lines = build(member.params, if stage then body(stage.lines, member.line) else "")
	table.move(lines, 1, #lines, #setup + 1, setup)
	local names = {}
	for _, param in member.params do
		table.insert(names, param.name)
	end
	local function candidate(list: { string }, label: string?): sandbox.Candidate
		local trimmed = table.clone(list)
		while trimmed[#trimmed] == "nil" do
			table.remove(trimmed)
		end
		-- A callback written above the call goes when its argument was left out.
		local used = {}
		local passed = " " .. table.concat(trimmed, " ") .. " "
		for _, line in setup do
			if not string.match(line, "^local function ") then
				passed ..= line .. " "
			end
		end
		for _, line in setup do
			local name = string.match(line, "^local function ([%w_]+)%(")
			if not name or string.find(passed, `%W{name}%W`) then
				table.insert(used, line)
			end
		end
		return {
			member = member.name,
			setup = used,
			target = target,
			args = trimmed,
			subject = subject,
			label = label,
			names = names,
		}
	end
	local out = { candidate(args, nil) }
	for index, param in member.params do
		if param.name ~= "..." and param.type then
			for _, edge in values.edges(param.type, aliases) do
				local edged = table.clone(args)
				edged[index] = edge.code
				table.insert(out, candidate(edged, `{edge.label} for {param.name}`))
			end
		end
	end
	return out
end

-- This machine's folders, as values may hold them: a test that expects one passes only here.
local function machineFolders(): { string }
	local found = {}
	for _, folder in { process.cwd, process.env.USERPROFILE, process.env.HOME } do
		local trimmed = string.gsub(folder or "", "[/\\]+$", "")
		if #trimmed > 3 then
			table.insert(found, trimmed)
			table.insert(found, (string.gsub(trimmed, "\\", "/")))
		end
	end
	return found
end

-- Whether `value` holds a string with one of `folders` in it.
local function onlyHere(value: any, folders: { string }, seen: { [any]: boolean }?): boolean
	if type(value) == "string" then
		for _, folder in folders do
			if string.find(value, folder, 1, true) then
				return true
			end
		end
	elseif type(value) == "table" then
		local visited = seen or {}
		if visited[value] then
			return false
		end
		visited[value] = true
		for key, item in value do
			if onlyHere(key, folders, visited) or onlyHere(item, folders, visited) then
				return true
			end
		end
	end
	return false
end

-- `text` as comment lines of at most 100 columns.
local function comment(text: string): string
	local lines, line = {}, "--"
	for word in string.gmatch(text, "%S+") do
		if #line + 1 + #word > 100 and line ~= "--" then
			table.insert(lines, line)
			line = "--"
		end
		line ..= " " .. word
	end
	table.insert(lines, line)
	return table.concat(lines, "\n")
end

-- The local a spec mocks a library as: "fs" for "@lune/fs", unless the module's alias has it.
local function fenceName(library: string, alias: string): string
	local name = string.match(library, "[%w_]+$") :: string
	return if name == alias then name .. "Mock" else name
end

-- The type a parameter or return is, as a name another member's parameter can share: "System"
-- for `System?`, "Result.Result" for `Result.Result<Page>`; nil for a built-in or a table type.
local PRIMITIVE = { number = true, string = true, boolean = true, any = true, ["nil"] = true, unknown = true }
local function typeName(text: string?): string?
	local name = string.match(text or "", "^%s*([%a_][%w_%.]*)%s*<?.-%??%s*$")
	return if name and not PRIMITIVE[name] then name else nil
end

-- A call's code, to tell calls apart (an argument a proxy stands for shows as `?`).
local function code(candidate: sandbox.Candidate): string
	local shown = table.clone(candidate.args)
	for at in candidate.learn or ({} :: { [number]: sandbox.Learner }) do
		shown[at] = "?"
	end
	return `{table.concat(candidate.setup, "\n")}\n{candidate.target}({table.concat(shown, ", ")})`
end

-- A call that passes recording proxies where `candidate` passes a table it built blind (`{}` for a
-- type it could not read, a record that may lack fields), so the next calls get the real shape.
-- Each argument's plain value, where it is plain data (the search may change those).
local function plainArgs(candidate: sandbox.Candidate): { [number]: any }
	local plains = table.clone(candidate.values or {})
	for at, arg in candidate.args do
		if plains[at] == nil then
			local plain, value = search.value(arg)
			plains[at] = if plain then value else nil
		end
	end
	return plains
end

-- A copy of a call with one argument changed to a plain value.
local function withArg(candidate: sandbox.Candidate, at: number, value: any): sandbox.Candidate
	local changed = table.clone(candidate)
	changed.seed, changed.edge, changed.label, changed.alone, changed.boundary = nil, nil, nil, nil, nil
	local made: { [number]: any } = table.clone(candidate.values or {})
	made[at] = value
	changed.values, changed.args = made, table.clone(candidate.args)
	changed.args[at] = literal.write(value) or "nil"
	return changed
end

local function learnerOf(candidate: sandbox.Candidate): sandbox.Candidate?
	local learn = {}
	for at, arg in candidate.args do
		if string.sub(arg, 1, 1) == "{" then
			learn[at] = { node = trace.node(), state = { learned = false } }
		end
	end
	if next(learn) == nil then
		return nil
	end
	local learner = table.clone(candidate)
	learner.seed, learner.edge, learner.alone, learner.label, learner.learn = nil, nil, nil, nil, learn
	return learner
end

-- The plan, the sandbox's context and every call that could have been a test.
local function build(
	report: inspect.Report,
	specFile: string,
	options: Options
): (Plan, sandbox.Context, { minimise.Entry }, measure.Result?)
	local existing = options.existing
	local alias = (if existing then spec.existingAlias(existing, report.name) else nil) or spec.alias(report)
	local plan: Plan = { alias = alias, tests = {}, findings = {}, dropped = {} }
	-- One the instrumenter cannot count comes back as it is: it still runs.
	local instrumented = instrument.safe(fs.readFile(report.module), report.module, luau.compile)
	local context: sandbox.Context = {
		file = report.module,
		alias = alias,
		specFile = specFile,
		runtime = options.runtime,
		runtimeFiles = options.runtimeFiles,
		tree = options.tree,
		treeProblem = options.treeProblem,
		instrumented = instrumented,
		backstage = sandbox.needsBackstage(instrumented.source),
		stubs = {},
	}
	context.timers = not context.backstage and sandbox.needsTimers(fs.readFile(report.module))
	if existing and context.backstage then
		plan.problem = `{report.module} uses the engine; its tests each make a stage: generate them into a new spec`
		return plan, context, {}
	end

	-- What the specs reach already: a member with tests is searched too while they leave some of
	-- the module unrun, and a call is kept only for what they do not reach.
	local measured = if options.specs
		then measure.module(context, fs.readFile(report.module), options.specs, nil, {})
		else nil
	local open = measured ~= nil
		and (measured.score.lines < measured.score.linesTotal or measured.score.branches < measured.score.branchesTotal)
	local pool = {}
	local aliases = spec.typeAliases(report, options.tree)
	local moduleSource = fs.readFile(report.module)
	local stage = if context.backstage
		then {
			lines = string.split(moduleSource, "\n"),
			characters = string.find(moduleSource, "%.Character%f[^%w_]") ~= nil,
		}
		else nil
	for _, member in report.members do
		local untested = #member.tests == 0
		if (untested or open) and (options.member == nil or options.member == member.name) then
			local list = seeds(member, alias, report, aliases, stage)
			for index, each in list do
				-- The first call is written; an edge case only when it does other than the first.
				each.seed, each.edge = untested and index == 1, untested and index > 1
				each.alone = if index > 1 then code(list[1]) else nil
				table.insert(pool, each)
			end
		end
	end
	if #pool == 0 and #report.members > 0 then
		return plan, context, {}, measured -- each member has tests (a module with none may still make some as it runs)
	end
	for _, each in table.clone(pool) do
		local learner = learnerOf(each)
		if learner then
			table.insert(pool, learner)
		end
	end

	local fences: { [string]: string } = {}
	for _, library in sandbox.FENCES do
		fences[library] = fenceName(library, alias)
	end
	local folders = machineFolders()
	local source = fs.readFile(report.module)
	local constants = search.constants(source, search.borrowed(source, report.module, options.tree))
	local colons: { [string]: boolean } = {}
	for name in string.gmatch(source, "function%s+[%w_%.]+:([%w_]+)") do
		colons[name] = true
	end
	local known: { [string]: boolean } = {}
	for _, member in report.members do
		known[member.name] = true
	end

	-- Module-style objects: what each member returns, by type name, and the calls that take one.
	local returns: { [string]: string? } = {}
	local takers: { [string]: { { seed: sandbox.Candidate, at: number } } } = {}
	local params: { [string]: { inspect.Param } } = {}
	for _, member in report.members do
		returns[member.name], params[member.name] = typeName(member.returns), member.params
	end
	for _, each in pool do
		if each.seed and not each.label and not each.subject then
			for at, param in params[each.member] do
				local name = typeName(param.type)
				if name and at <= #each.args then
					takers[name] = takers[name] or {}
					table.insert(takers[name], { seed = each, at = at })
				end
			end
		end
	end
	local chained: { [string]: boolean } = {}

	local kept: { minimise.Entry } = {}
	local valid: { minimise.Entry } = {} -- every call that could be a test, kept or not
	local covered: { [number]: boolean } = {}
	for key in measured and measured.hits or {} :: { [number]: number } do
		covered[key] = true
	end
	local perMember: { [string]: number } = {} -- calls kept, by member
	local messages: { [string]: boolean } = {} -- member and error message, of kept calls
	local tried: { [string]: boolean } = {} -- each call tried, by its code
	local findings: { [string]: boolean } = {}
	local explored: { [string]: boolean } = {} -- objects whose methods are being searched
	local started = os.clock()
	local bySubject: { [string]: { sandbox.Candidate } } = {} -- calls on each object, to follow others
	local function register(candidate: sandbox.Candidate)
		local subject = candidate.subject
		if subject and not candidate.learn and not candidate.after then
			bySubject[subject] = bySubject[subject] or {}
			table.insert(bySubject[subject], candidate)
		end
	end
	for _, each in pool do
		register(each)
	end
	local outcomes: { [string]: string } = {} -- what each call that ran did, by its code
	-- The code a call ran, and how it ended, to tell two calls' paths apart.
	local function path(observation: sandbox.Observation): string
		local keys = {}
		for key in observation.hits do
			table.insert(keys, key)
		end
		table.sort(keys)
		return `{observation.error or ""}\0{table.concat(keys, " ")}`
	end
	local function find(text: string)
		if not findings[text] then
			findings[text] = true
			table.insert(plan.findings, text)
		end
	end
	-- Calls on an object: each of its methods, with no arguments and with recording proxies.
	local function objectCalls(
		setup: { string },
		subject: string?,
		holder: string,
		methods: { sandbox.Method },
		origin: string?
	): { sandbox.Candidate }
		local out = {}
		for _, method in methods do
			if known[method.name] and not method.own then
				continue -- the module's own function, through its class: tested as itself
			end
			local colon = colons[method.name] or not method.own
			local count = if colon then math.max(method.arity - 1, 0) else method.arity
			local base: sandbox.Candidate = {
				member = if origin then `{origin}.{method.name}` else method.name,
				setup = setup,
				target = `{holder}{if colon then ":" else "."}{method.name}`,
				args = {},
				subject = subject,
			}
			table.insert(out, base)
			if count > 0 then
				local learning = table.clone(base)
				learning.args, learning.learn = table.create(count, "nil"), {}
				for at = 1, count do
					(learning.learn :: any)[at] = { node = trace.node(), state = { learned = false } }
				end
				table.insert(out, learning)
			end
		end
		return out
	end

	-- Round by round: run the pool, keep what reaches new code, and make the next pool from it.
	local waiting: { sandbox.Candidate } = {} -- calls past a round's cap, for the next
	for round = 1, MAX_ROUNDS do
		local run = sandbox.run(context, pool)
		local nextPool: { sandbox.Candidate }, front = {}, 0
		-- What a learning call built goes `first`, ahead of the changes of other calls, so the round's
		-- cap on the pool does not drop it.
		local function place(candidate: sandbox.Candidate, first: boolean?)
			front += if first then 1 else 0
			table.insert(nextPool, if first then front else #nextPool + 1, candidate)
		end
		local function add(candidate: sandbox.Candidate, first: boolean?)
			local text = code(candidate)
			if not tried[text] then
				tried[text] = true
				place(candidate, first)
				register(candidate)
			end
		end
		-- Each plain argument changed one way at a time, the arguments taking turns, after each made
		-- equal to another (few, and no change of one argument alone finds them). `from` is the path
		-- of the call, so one at a number the source holds is a boundary.
		local function vary(candidate: sandbox.Candidate, from: string?)
			local byArg, longest, plains = {}, 0, plainArgs(candidate)
			for at in candidate.args do
				byArg[at] = if plains[at] ~= nil then search.variants(plains[at], constants) else {}
				longest = math.max(longest, #byArg[at])
			end
			local changes = search.aliases(plains, #candidate.args)
			for turn = 1, longest do
				for at in candidate.args do
					if byArg[at][turn] ~= nil then
						table.insert(changes, { at = at, value = byArg[at][turn] })
					end
				end
			end
			for count, change in changes do
				if count > VARIANTS then
					break
				end
				local changed = withArg(candidate, change.at, change.value)
				changed.boundary = if type(change.value) == "number" and constants.exact[change.value]
					then from
					else nil
				add(changed)
			end
		end
		if round == 1 and type(run.module) == "table" then
			-- Functions the source did not show: a module built at run time (`return new()`).
			local found = {}
			for _, method in sandbox.methods(run.module) do
				if not known[method.name] and (options.member == nil or options.member == method.name) then
					table.insert(found, method)
				end
			end
			for _, each in objectCalls({}, nil, alias, found, nil) do
				add(each)
			end
		elseif round == 1 and type(run.module) == "function" and #report.members == 0 then
			-- A module that is one function: called as itself.
			local arity, vararg = debug.info(run.module, "a")
			for _, each in objectCalls({}, nil, alias, { { name = alias, own = true, arity = arity, vararg = vararg } }) do
				each.target = alias
				add(each)
			end
		end
		for index, candidate in pool do
			local observation = run.observations[index]
			local call = `{candidate.target}({table.concat(candidate.args, ", ")})`
			if candidate.learn then
				-- A learning call: build the argument from what it learned, and learn more while it does.
				local built = table.clone(candidate)
				local made: { [number]: any } = table.clone(candidate.values or {})
				built.learn, built.values, built.args = nil, made, table.clone(candidate.args)
				local more = false
				for at, learner in candidate.learn do
					local value = trace.value(learner.node)
					made[at], built.args[at] = value, literal.write(value) or "{}"
					more = more or learner.state.learned
					learner.state.learned = false
				end
				add(built, true)
				-- Its changes too: the built call may reach nothing new, and a change of a field it
				-- learned may (`trade.from == userId`, `type(message.id) == "string"`).
				vary(built, nil)
				if more and round < ROUNDS then
					local again = table.clone(candidate)
					again.target = candidate.target -- the same call, learning further
					pool[index] = again
					place(again, true)
				end
				continue
			end
			if observation.setup then
				if candidate.seed then
					table.insert(plan.dropped, `{call}: its setup failed: {observation.setup}`)
				end
				continue
			elseif observation.hung then
				find(`{call} never finished: {observation.error}`)
				continue
			elseif observation.crash then
				if candidate.seed or candidate.edge then
					find(`{call} crashed: {observation.error}`)
				end
				continue
			elseif
				onlyHere({ observation.values :: any, observation.error, observation.changed, observation.io }, folders)
			then
				if candidate.seed or candidate.edge then
					table.insert(plan.dropped, `{call}: what it gives holds this machine's folders`)
				end
				continue
			elseif existing and #observation.io > 0 then
				table.insert(plan.dropped, `{call} calls Lune's libraries, which {specFile} does not mock`)
				continue
			end
			local did = sandbox.outcome(observation)
			outcomes[code(candidate)] = did
			local entry = { candidate = candidate, observation = observation }
			local novel = false
			for key in observation.hits do
				novel = novel or not covered[key]
			end
			-- An error is new by its words, without the arguments' text it repeats ("text: unknown setting").
			local message = nil
			if not observation.ok then
				local words = observation.error or ""
				for _, value in candidate.values or ({} :: { [number]: any }) do
					if type(value) == "string" and value ~= "" then
						words = string.gsub(words, string.gsub(value, "%p", "%%%0"), "")
					end
				end
				message = `{candidate.member}\0{words}`
			end
			novel = novel or (message ~= nil and not messages[message])
			-- At a number the source holds, a call that runs other code than the one it came from: a
			-- boundary, whose test fails when the comparison moves (`>=` to `>`).
			novel = novel or (candidate.boundary ~= nil and candidate.boundary ~= path(observation))
			-- After another call, one that gives other than it does alone: the other changed the object.
			novel = novel or (candidate.alone ~= nil and outcomes[candidate.alone] ~= did)
			local keep = candidate.seed or (novel and (perMember[candidate.member] or 0) < PER_MEMBER)
			if keep or #valid < VALID then
				table.insert(valid, entry)
			end
			if not keep then
				continue
			end
			perMember[candidate.member] = (perMember[candidate.member] or 0) + 1
			for key in observation.hits do
				covered[key] = true
			end
			if message then
				messages[message] = true
			end
			table.insert(kept, entry)
			if os.clock() - started > explore.BUDGET then
				continue
			end
			vary(candidate, path(observation))
			-- What it returned, passed to the calls that take its type: `emit(system)` after `new()`, and
			-- `take(sent)` or `order(sent)` again after `sent = order(...)` (state a call returns anew).
			local returned = returns[candidate.member]
			if returned and observation.ok and type(observation.values[1]) == "table" and not candidate.after then
				local holder = spec.instanceName(string.match(returned, "[%w_]+$") :: string)
				for _, taker in takers[returned] or ({} :: { { seed: sandbox.Candidate, at: number } }) do
					local key = `{candidate.member}\0{taker.seed.member}\0{taker.at}`
					if not chained[key] then
						chained[key] = true
						local passing = table.clone(taker.seed)
						passing.seed, passing.subject = nil, holder
						passing.setup = table.clone(candidate.setup)
						table.move(taker.seed.setup, 1, #taker.seed.setup, #passing.setup + 1, passing.setup)
						table.insert(passing.setup, `local {holder} = {call}`)
						passing.args = table.clone(taker.seed.args)
						passing.args[taker.at] = holder
						add(passing)
					end
				end
			end
			-- An object it returned: its methods, called on it.
			local methods = observation.methods
			if methods and #methods > 0 and not candidate.subject and not explored[candidate.target] then
				explored[candidate.target] = true
				local holder = if candidate.member == "new" or not string.match(candidate.member, "^[%a_][%w_]*$")
					then spec.instanceName(alias)
					else candidate.member
				local setup = table.clone(candidate.setup)
				table.insert(setup, `local {holder} = {call}`)
				local origin = if holder == candidate.member then `{holder}()` else nil
				for _, each in objectCalls(setup, holder, holder, methods, origin) do
					add(each)
				end
			elseif candidate.subject and observation.ok and not candidate.after then
				-- After this call, the subject's other methods: what the call changed shows.
				local setup = table.clone(candidate.setup)
				table.insert(setup, call)
				local short = string.match(call, "[:%.]([%w_]+%(.*)$") :: string
				local made = table.concat(candidate.setup, "\n")
				for _, other in bySubject[candidate.subject] do
					if other.member ~= candidate.member and table.concat(other.setup, "\n") == made then
						local followed = table.clone(other)
						followed.setup, followed.after, followed.seed, followed.edge = setup, short, nil, nil
						followed.alone, followed.boundary = code(other), nil
						add(followed)
					end
				end
			end
		end
		-- What a round's cap left over runs in the next, behind what learning calls built and ahead of
		-- the new changes: the search ends when nothing is left to try, not when a round is full.
		local queue = table.move(nextPool, 1, front, 1, {})
		table.move(waiting, 1, #waiting, #queue + 1, queue)
		table.move(nextPool, front + 1, #nextPool, #queue + 1, queue)
		if #queue == 0 or os.clock() - started > explore.BUDGET then
			break
		end
		-- The members take turns, so one with many changes to try leaves room for the others.
		local byMember: { [string]: { sandbox.Candidate } }, members = {}, {}
		for _, each in queue do
			if not byMember[each.member] then
				byMember[each.member] = {}
				table.insert(members, each.member)
			end
			table.insert(byMember[each.member], each)
		end
		pool, waiting = {}, {}
		for turn = 1, #queue do
			for _, member in members do
				local each = byMember[member][turn]
				if each then
					table.insert(if #pool < explore.POOL then pool else waiting, each)
				end
			end
		end
	end

	-- The fewest calls that keep what the kept ones reach, and the mutants any call catches.
	kept = minimise.select(context, source, valid, measured)

	-- Each member's tests together, in the order the members were first kept.
	local rank: { [string]: number } = {}
	for index, each in kept do
		rank[each.candidate.member] = rank[each.candidate.member] or index
	end
	local order = {}
	for index in kept do
		order[index] = index
	end
	table.sort(order, function(a, b)
		local ra, rb = rank[kept[a].candidate.member], rank[kept[b].candidate.member]
		return ra < rb or (ra == rb and a < b)
	end)
	local sorted = {}
	for _, index in order do
		table.insert(sorted, kept[index])
	end

	-- The calls again in the order the spec runs them, each seeing what the tests before it left in
	-- the module, and once more with os.time starting later: what changes reads the clock, and is
	-- checked by its type.
	local again = {}
	for _, entry in sorted do
		table.insert(again, entry.candidate)
	end
	local inOrder = sandbox.run(context, again)
	local shifted = table.clone(context)
	shifted.shifted = true
	local rerun = sandbox.run(shifted, again)
	kept = {}
	for index, entry in sorted do
		local fresh, other = inOrder.observations[index], rerun.observations[index]
		-- One that broke after the calls before it is written as it first ran: the spec's run drops it.
		local observation = if fresh.setup or fresh.hung or fresh.crash then entry.observation else fresh
		if observation.ok and other.ok then
			observation.values = sandbox.loosen(observation.values, other.values)
			observation.changed = sandbox.loosen(observation.changed, other.changed)
		end
		table.insert(kept, { candidate = entry.candidate, observation = observation })
	end

	local tests: { render.Test } = {}
	local used: { [string]: { [string]: boolean } } = {} -- test name -> libraries it calls
	local owners: { [string]: { [number]: number } } = {} -- test name -> what its call reached
	local lines = string.split(source, "\n")
	local firsts: { [string]: boolean } = {}
	for _, each in kept do
		local candidate, observation = each.candidate, each.observation
		local kind: "main" | "edge" = if firsts[candidate.member] then "edge" else "main"
		local made = render.test(candidate, observation, kind, fences, used :: any, function(name)
			return render.when(lines, instrumented.branches, #instrumented.functions, observation.hits, owners[name])
		end)
		firsts[candidate.member] = true
		if existing and string.find(existing, literal.string(made.name), 1, true) then
			continue
		end
		used[made.name] = {}
		owners[made.name] = observation.hits
		for _, io in observation.io do
			used[made.name][io.library] = true
		end
		table.insert(tests, made)
	end

	-- The spec as it will be written, with the libraries its tests call mocked (`all`: every one,
	-- so a run of it never reaches the machine). It is run until it passes whole RUNS times in a row.
	local function text(list: { render.Test }, all: boolean?): (string?, string?)
		local libraries = {}
		for _, made in list do
			for library in used[made.name] do
				libraries[library] = true
			end
		end
		local before = {}
		for _, library in sandbox.FENCES do
			if all or libraries[library] then
				table.insert(before, `local {fences[library]} = Playthrough.mock("{library}")`)
			end
		end
		if existing then
			return spec.merge(existing, report, specFile, list :: any)
		end
		return spec.render(
			report,
			specFile,
			options.runtime,
			alias,
			list :: any,
			comment(string.format(HEADER, report.module)),
			before,
			if context.backstage then sandbox.backstageSetup(context) elseif context.timers then sandbox.TIMERS else nil,
			context.backstage
		)
	end
	local passes = 0
	while #tests > 0 and passes < RUNS do
		local written = text(tests, true) :: string
		local globals = sandbox.globals()
		local result = sandbox.runSpec(context, written, globals)
		local failed: { [string]: string } = {}
		for _, case in result.tests do
			if case.status ~= "passed" then
				failed[case.name] = case.error or case.status
			end
		end
		if result.error then
			plan.problem = `the generated spec did not load: {result.error}`
			break
		end
		if next(failed) == nil then
			passes += 1
		else
			passes = 0
			local stable = {}
			for _, made in tests do
				if failed[made.name] then
					table.insert(plan.dropped, `{made.name}: it failed when the spec ran: {failed[made.name]}`)
				else
					table.insert(stable, made)
				end
			end
			tests = stable
		end
	end
	plan.tests = tests :: any
	if #tests > 0 and not plan.problem then
		local written, why = text(tests)
		plan.text, plan.problem = written, why
	end
	return plan, context, valid, measured
end

-- Plans tests for `report`'s untested members by running them. The same as spec.plan's answer,
-- with what was found and left out and, given the specs, what they reach and catch before and
-- after.
function explore.plan(report: inspect.Report, specFile: string, options: Options): Plan
	local plan, context, entries, before = build(report, specFile, options)
	local specs = options.specs
	if not specs or not before or plan.problem then
		return plan
	end
	-- Again with the new tests, or with the calls the search made: they name the closest call.
	local all = table.clone(specs)
	if plan.text and not fs.isFile(specFile) then
		table.insert(all, { file = specFile, path = paths.segments((string.gsub(specFile, "%.luau$", ""))) })
	end
	local after = if plan.text or #entries > 0
		then measure.module(context, fs.readFile(report.module), all, plan.text, entries)
		else before
	plan.before, plan.after, plan.left, plan.survivors = before.score, after.score, after.left, after.survivors
	return plan
end

return explore
