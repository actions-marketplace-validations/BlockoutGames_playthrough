--!strict
-- Where a run ran, for the report's environment panel: Playthrough's and Lune's versions, the
-- system, the commit and branch, and the CI job when there is one. Read when the document is
-- written; each part is left out when it cannot be found.

local process = require("@lune/process")
local embedded = require("../embedded")

local environment = {}

export type Environment = {
	playthrough: string,
	lune: string,
	os: string,
	arch: string,
	commit: string?,
	branch: string?,
	ci: string?, -- "GitHub Actions", "GitLab CI" or "CI"
	job: string?, -- a link to the CI job
	-- Set by the command that ran the tests, when it knows them.
	workers: number?,
	retries: number?,
	shard: string?, -- "2/4"
	filter: string?, -- the files, --grep or --test the run was limited to
	placeBuild: number?, -- seconds to build the test place (integration and end-to-end)
}

local function git(...: string): string?
	local ok, result = pcall(process.exec, "git", { ... })
	local text = if ok and result.ok then string.match(result.stdout, "^%s*(.-)%s*$") else nil
	return if text and text ~= "" then text else nil
end

local function env(name: string): string?
	local value = process.env[name]
	return if value and value ~= "" then value else nil
end

function environment.read(): Environment
	local ci, job = nil, nil
	if env("GITHUB_ACTIONS") then
		ci = "GitHub Actions"
		local server, repository, run = env("GITHUB_SERVER_URL"), env("GITHUB_REPOSITORY"), env("GITHUB_RUN_ID")
		job = if server and repository and run then `{server}/{repository}/actions/runs/{run}` else nil
	elseif env("GITLAB_CI") then
		ci = "GitLab CI"
		job = env("CI_JOB_URL")
	elseif env("CI") then
		ci = "CI"
	end
	local commit = env("GITHUB_SHA") or env("CI_COMMIT_SHA")
	local branch = env("GITHUB_HEAD_REF") or env("GITHUB_REF_NAME") or env("CI_COMMIT_REF_NAME")
	return {
		playthrough = embedded.version,
		lune = string.match(_VERSION, "^Lune ([%w%.%-]+)") or _VERSION,
		os = process.os,
		arch = process.arch,
		commit = if commit then string.sub(commit, 1, 12) else git("rev-parse", "--short=12", "HEAD"),
		branch = branch or git("rev-parse", "--abbrev-ref", "HEAD"),
		ci = ci,
		job = job,
	}
end

-- What a run was limited to, for the panel: its file filters, --grep and --test, or nil.
function environment.filter(positional: { string }, grep: string?, test: string?, grepInvert: string?): string?
	local parts = table.clone(positional)
	if grep then
		table.insert(parts, `--grep "{grep}"`)
	end
	if grepInvert then
		table.insert(parts, `--grep-invert "{grepInvert}"`)
	end
	if test then
		table.insert(parts, `--test "{test}"`)
	end
	return if #parts > 0 then table.concat(parts, " ") else nil
end

return environment
