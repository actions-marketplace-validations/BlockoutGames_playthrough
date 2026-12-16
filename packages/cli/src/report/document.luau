--!strict
-- One run as data (data/<kind>.json in the report folder): what the HTML report shows and what
-- merge-reports joins. Coverage is kept raw, as what each file measures plus the hits, so the
-- coverage of several shards adds up when they are merged.

local fs = require("@lune/fs")
local Protocol = require("../../../runtime/src/Shared/Protocol")
local environment = require("./environment")
local prepare = require("../coverage/prepare")
local source = require("./source")
local summary = require("../coverage/summary")

local document = {}

document.VERSION = 1

export type Coverage = {
	lines: { [string]: { number } },
	functions: summary.Functions,
	branches: summary.Branches,
	hits: Protocol.EncodedCoverage,
	sources: { [string]: string },
	threshold: number, -- [coverage] lines
	-- [coverage] functions, branches and perFile, and watermarks; nil in documents from before them.
	minimums: { functions: number, branches: number, perFile: number }?,
	watermarks: { number }?,
	html: boolean?, -- whether [coverage] formats has "html", so the Coverage page lists the files; nil is yes
}

export type Document = {
	version: number,
	kind: string, -- "unit", "integration" or "end-to-end"
	startedAt: number, -- os.time() when the run began
	seconds: number,
	shards: number, -- how many runs were merged into this one
	results: { Protocol.FileResult },
	coverage: Coverage?,
	snippets: source.Snippets?, -- the source around each failure, read when the run ended
	environment: environment.Environment?, -- where the run ran
	-- Set only on the page, never in data/<kind>.json: this run measured no coverage, so `coverage`
	-- is the last kept for the kind (data/coverage-<kind>.json), from the run started at this time.
	coverageFrom: number?,
}

-- The results without their raw coverage, which the document keeps once for the whole run.
local function strip(results: { Protocol.FileResult }): { Protocol.FileResult }
	local out = {}
	for _, file in results do
		local copy = table.clone(file)
		copy.coverage = nil
		table.insert(out, copy)
	end
	return out
end

function document.new(
	kind: string,
	results: { Protocol.FileResult },
	seconds: number,
	prepared: prepare.Prepared?,
	hits: Protocol.Coverage?,
	settings: {
		lines: number,
		functions: number,
		branches: number,
		perFile: number,
		watermarks: { number },
		formats: { string },
	}?
): Document
	local coverage: Coverage? = nil
	if prepared then
		local sources = {}
		for file in prepared do
			sources[file] = if fs.isFile(file) then fs.readFile(file) else ""
		end
		coverage = {
			lines = prepare.lines(prepared),
			functions = prepare.functions(prepared),
			branches = prepare.branches(prepared),
			hits = Protocol.encodeCoverage(hits or {}),
			sources = sources,
			threshold = if settings then settings.lines else 0,
			minimums = if settings
				then { functions = settings.functions, branches = settings.branches, perFile = settings.perFile }
				else nil,
			watermarks = if settings then settings.watermarks else nil,
			html = if settings then table.find(settings.formats, "html") ~= nil else nil,
		}
	end
	return {
		version = document.VERSION,
		kind = kind,
		startedAt = os.time() - math.floor(seconds),
		seconds = seconds,
		shards = 1,
		results = strip(results),
		coverage = coverage,
		snippets = source.collect(results),
		environment = environment.read(),
	}
end

-- Whether a decoded value is a document this version can read; the reason when it is not.
function document.check(value: any): (boolean, string?)
	if type(value) ~= "table" or type(value.results) ~= "table" or type(value.kind) ~= "string" then
		return false, "it is not a Playthrough report"
	end
	if value.version ~= document.VERSION then
		return false,
			`it is version {value.version} of the report data; this Playthrough reads version {document.VERSION}`
	end
	return true, nil
end

-- Joins the runs of one kind, such as the shards of a CI job: their results side by side, the
-- longest run's time (shards run at once) and the coverage of all of them.
function document.merge(documents: { Document }): Document
	assert(#documents > 0, "nothing to merge")
	local first = documents[1]
	local merged: Document = {
		version = document.VERSION,
		kind = first.kind,
		startedAt = first.startedAt,
		seconds = 0,
		shards = 0,
		results = {},
		coverage = nil,
		snippets = {},
		environment = first.environment,
	}
	local hits: Protocol.Coverage = {}
	for _, each in documents do
		assert(each.kind == first.kind, `cannot merge a {each.kind} report into a {first.kind} one`)
		merged.startedAt = math.min(merged.startedAt, each.startedAt)
		merged.seconds = math.max(merged.seconds, each.seconds)
		merged.shards += each.shards
		for _, file in each.results do
			table.insert(merged.results, file)
		end
		local snippets: source.Snippets = merged.snippets or {}
		merged.snippets = snippets
		for key, snippet in (each.snippets or {}) :: source.Snippets do
			snippets[key] = snippet
		end
		local coverage = each.coverage
		if coverage then
			-- The first shard's settings stand for all: the shards of a run share one config.
			local into: Coverage = merged.coverage
				or {
					lines = {},
					functions = {},
					branches = {},
					hits = {},
					sources = {},
					threshold = coverage.threshold,
					minimums = coverage.minimums,
					watermarks = coverage.watermarks,
					html = coverage.html,
				}
			merged.coverage = into
			for file, lines in coverage.lines do
				into.lines[file] = lines
				into.functions[file] = coverage.functions[file] or {}
				into.branches[file] = coverage.branches[file] or {}
				into.sources[file] = coverage.sources[file] or ""
			end
			into.threshold = math.max(into.threshold, coverage.threshold)
			Protocol.mergeCoverage(hits, coverage.hits)
		end
	end
	local coverage = merged.coverage
	if coverage then
		coverage.hits = Protocol.encodeCoverage(hits)
	end
	table.sort(merged.results, function(a, b)
		return a.file < b.file
	end)
	return merged
end

-- Runs of any kinds as one ("combined"): unit, integration and e2e coverage added together.
function document.combine(documents: { Document }): Document
	local all = {}
	for _, doc in documents do
		local copy = table.clone(doc)
		copy.kind = "combined"
		table.insert(all, copy)
	end
	return document.merge(all)
end

-- The coverage summary of a document, or nil when it measured none.
function document.summary(doc: Document): summary.Summary?
	local coverage = doc.coverage
	if not coverage then
		return nil
	end
	local hits: Protocol.Coverage = {}
	Protocol.mergeCoverage(hits, coverage.hits)
	return summary.build(coverage.lines, hits, coverage.functions, coverage.branches)
end

return document
