--!strict
-- Which calls become tests: the fewest that keep every line and branch the calls reached and
-- every mutant they catch (EvoSuite's and Pynguin's minimisation). Each mutant (mutate's: `<`
-- for `<=`, `-` for `+`, ...) on a line some call reached is run against the calls that reach
-- that line; a call catches it when it then does other than it did (another value, error or
-- change), so its test would fail.

local mutants = require("../../mutate/mutants")
local sandbox = require("./sandbox")

local minimise = {}

export type Entry = { candidate: sandbox.Candidate, observation: sandbox.Observation }

minimise.MUTANTS = 60 -- mutants run at most, picked evenly through the file
minimise.BUDGET = 15 -- seconds of running mutants at most
local PER_MUTANT = 40 -- calls run against one mutant at most

-- What the specs already hold: the counters they reach, and the mutants (by their place in
-- mutants.of) they catch.
export type Held = { hits: { [number]: number }, held: { [number]: boolean } }

-- The calls to write, in the order given: none only for what the specs hold already.
function minimise.select(context: sandbox.Context, source: string, entries: { Entry }, specs: Held?): { Entry }
	local lines: { [number]: { number } } = {} -- line -> the entries that reach it
	for index, entry in entries do
		for key in entry.observation.hits do
			if key > 0 then
				lines[key] = lines[key] or {}
				table.insert(lines[key], index)
			end
		end
	end
	local all, reached = mutants.of(source), {}
	for index, mutant in all do
		if lines[mutant.line] then
			table.insert(reached, index)
		end
	end
	local step = math.max(1, #reached / minimise.MUTANTS)
	local catches: { [number]: { [string]: boolean } } = {} -- entry -> what it holds in place
	for index, entry in entries do
		catches[index] = {}
		for key in entry.observation.hits do
			catches[index][`l{key}`] = true
		end
	end
	local started = os.clock()
	local position = 1
	while position <= #reached and os.clock() - started < minimise.BUDGET do
		local number = reached[math.floor(position)]
		local mutant = all[number]
		position += step
		local picked, list = {}, {}
		for _, index in lines[mutant.line] do
			local candidate = entries[index].candidate
			-- A mutant can make a huge argument hang inside a library call, where no tick stops it.
			if #picked < PER_MUTANT and not string.find(table.concat(candidate.args, ","), "string.rep", 1, true) then
				table.insert(picked, index)
				table.insert(list, candidate)
			end
		end
		if #list == 0 then
			continue
		end
		local mutated = table.clone(context)
		mutated.instrumented = { source = mutant.source, lines = {}, functions = {}, branches = {} }
		local run = sandbox.run(mutated, list)
		for slot, index in picked do
			if sandbox.outcome(run.observations[slot]) ~= sandbox.outcome(entries[index].observation) then
				catches[index][`m{number}`] = true
			end
		end
	end

	-- The seeds, then greedily the call that holds most of what is not yet held.
	local chosen: { [number]: boolean } = {}
	local held: { [string]: boolean } = {}
	if specs then
		for key in specs.hits do
			held[`l{key}`] = true
		end
		for number in specs.held do
			held[`m{number}`] = true
		end
	end
	local function take(index: number)
		chosen[index] = true
		for element in catches[index] do
			held[element] = true
		end
	end
	for index, entry in entries do
		if entry.candidate.seed then
			take(index)
		end
	end
	while true do
		local best, most = nil, 0
		for index in entries do
			if not chosen[index] then
				local count = 0
				for element in catches[index] do
					count += if held[element] then 0 else 1
				end
				if count > most then
					best, most = index, count
				end
			end
		end
		if not best then
			break
		end
		take(best)
	end
	local out = {}
	for index, entry in entries do
		if chosen[index] then
			table.insert(out, entry)
		end
	end
	return out
end

return minimise
