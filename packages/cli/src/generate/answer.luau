--!strict
-- What generate measured, as lines to read: coverage and mutation before and after, then what is
-- left for a test written by hand (each arm no test takes and the way it must go, each function
-- never called), the mutants no test catches and the calls that crashed or hung. Each list shows
-- at most `limit`, then how many more and `more`, where the rest are.

local answer = {}

local function percent(count: number, total: number): string
	return if total == 0 then "-" else `{math.floor(count / total * 100)}%`
end

-- `generated` is generate --json's answer.
function answer.lines(generated: { [string]: any }, limit: number, more: string?): { string }
	local out = {}
	local before, after = generated.before, generated.after
	if after then
		local parts = {}
		for _, pair in { { "lines", "linesTotal" }, { "branches", "branchesTotal" }, { "mutation", "mutants" } } do
			local name, total = pair[1], pair[2]
			local key = if name == "mutation" then "killed" else name
			table.insert(
				parts,
				`{name} {percent(before[key], before[total])} -> {percent(after[key], after[total])} ({after[key]}/{after[total]})`
			)
		end
		table.insert(out, table.concat(parts, ", "))
	end
	local function list(title: string, hint: string, items: { any }?, show: (any) -> string)
		if not items or #items == 0 then
			return
		end
		table.insert(out, `{title} {#items} ({hint}):`)
		for index, item in items do
			if index > limit then
				table.insert(out, `  ... {#items - limit} more{if more then ": " .. more else ""}`)
				break
			end
			table.insert(out, "  " .. show(item))
		end
	end
	list("left", "no test reaches these: write a test for each", generated.left, function(item)
		if not item.condition then
			return `line {item.line} {item.member}: never called`
		end
		local closest = if item.closest then `; closest call: {item.closest}` else ""
		return `line {item.line} {item.member}: make \`{item.condition}\` {item.way}{closest}`
	end)
	list("survivors", "no test fails when the code changes so: check what it does", generated.survivors, function(item)
		local likely = if item.likely then ` (likely equivalent: {item.likely})` else ""
		return `line {item.line}: {item.change} in \`{item.code}\`{likely}`
	end)
	list("findings", "calls that crashed or never finished", generated.findings, function(item)
		return item
	end)
	return out
end

return answer
