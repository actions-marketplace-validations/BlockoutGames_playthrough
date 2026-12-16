--!strict
-- Where a run ran (packages/cli/src/report/environment.luau): the CI and its job from the
-- environment, the commit and branch from it, and what the run was limited to.
local Playthrough = require("../../../packages/runtime/src")
local process = require("@lune/process")
local environment = require("../../../packages/cli/src/report/environment")
local test, expect = Playthrough.test, Playthrough.expect

local NAMES = {
	"GITHUB_ACTIONS",
	"GITHUB_SERVER_URL",
	"GITHUB_REPOSITORY",
	"GITHUB_RUN_ID",
	"GITHUB_SHA",
	"GITHUB_HEAD_REF",
	"GITHUB_REF_NAME",
	"GITLAB_CI",
	"CI_JOB_URL",
	"CI_COMMIT_SHA",
	"CI_COMMIT_REF_NAME",
	"CI",
}

-- What environment.read gives with only `vars` set of the variables it reads, the rest restored after.
local function readWith(vars: { [string]: string }): environment.Environment
	local saved = {}
	for _, name in NAMES do
		saved[name] = process.env[name]
		process.env[name] = vars[name]
	end
	local ok, read = pcall(environment.read)
	for _, name in NAMES do
		process.env[name] = saved[name]
	end
	assert(ok, read)
	return read
end

return Playthrough.spec(function()
	test("names the CI and links its job", function()
		local github = readWith({
			GITHUB_ACTIONS = "true",
			GITHUB_SERVER_URL = "https://github.com",
			GITHUB_REPOSITORY = "owner/game",
			GITHUB_RUN_ID = "42",
			GITHUB_SHA = "0123456789abcdef0123",
			GITHUB_REF_NAME = "main",
		})
		expect(github.ci).toBe("GitHub Actions")
		expect(github.job).toBe("https://github.com/owner/game/actions/runs/42")
		expect(github.commit).toBe("0123456789ab")
		expect(github.branch).toBe("main")
		expect(readWith({ GITHUB_ACTIONS = "true" }).job).toBeNil()
		local gitlab = readWith({ GITLAB_CI = "true", CI_JOB_URL = "https://gitlab.com/job/7" })
		expect(gitlab.ci).toBe("GitLab CI")
		expect(gitlab.job).toBe("https://gitlab.com/job/7")
		expect(readWith({ CI = "true" }).ci).toBe("CI")
		expect(readWith({}).ci).toBeNil()
	end)

	test("filter lists the files, --grep, --grep-invert and --test, or nil for a whole run", function()
		expect(environment.filter({ "tests/Shop" }, "buys", "Shop › refunds", "slow")).toBe(
			'tests/Shop --grep "buys" --grep-invert "slow" --test "Shop › refunds"'
		)
		expect(environment.filter({})).toBeNil()
	end)
end)
