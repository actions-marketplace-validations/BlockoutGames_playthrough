--!strict
-- The playthrough process: arguments in, a command run, its exit code out.
local Playthrough = require("../../packages/runtime/src")
local system = require("./system")
local test, expect = Playthrough.test, Playthrough.expect

local machine = system.install("main")

-- Starts `playthrough ...args` as the process would: main.luau runs at load and exits.
local function playthrough(...: string): (number?, string, string)
	machine.process.args = { ... }
	Playthrough.mock("@lune/process", machine.process) -- loads main.luau afresh
	table.clear(machine.stderr)
	local code = machine.run(function()
		(require :: any)("../../packages/cli/src/main")
	end)
	return code, machine.output(), table.concat(machine.stderr)
end

return Playthrough.spec(function()
	test("--version prints the version and exits 0", function()
		local code, out = playthrough("--version")
		expect(code).toBe(0)
		expect(out).toBe("playthrough dev")
	end)

	test("help lists each command, then each option list once", function()
		for _, words in { {}, { "help" }, { "run", "--help" } } do
			local code, out = playthrough(table.unpack(words))
			expect(code).toBe(0)
			expect(out).toContain("playthrough run [filters...]")
			expect(out).toContain("playthrough completions <shell>")
		end
		local _, out = playthrough("help")
		expect(out).toContain("Options for run\n")
		expect(out).toContain("Options for test: every option of run, and\n  --unit")
		expect(out).toContain("  --grep <text>")
		local _, count = string.gsub(out, "Options for ", "")
		expect(count).toBeLessThan(15)
	end)

	test("completions prints a shell's script, and names the shells for any other", function()
		local code, out = playthrough("completions", "bash")
		expect(code).toBe(0)
		expect(out).toContain("complete")
		local failed, _, err = playthrough("completions", "tcsh")
		expect(failed).toBe(2)
		expect(err).toBe("playthrough: completions takes one of bash, zsh, fish, powershell\n")
	end)

	test("an unknown command or an option the command does not take exits 2, saying so", function()
		local code, _, err = playthrough("lint")
		expect(code).toBe(2)
		expect(err).toBe('playthrough: unknown command "lint" (see playthrough help)\n')
		code, _, err = playthrough("hooks", "--grep", "x")
		expect(code).toBe(2)
		expect(err).toBe("playthrough: hooks does not take --grep (see playthrough help)\n")
	end)

	test("told to by an editor, it watches its input while the command runs", function()
		local stdio = machine.stdio
		Playthrough.mocked(stdio.readLine).mockImplementationOnce(function(): string
			return coroutine.yield() -- input still open
		end)
		machine.process.env.PLAYTHROUGH_STOP_ON_EOF = "1"
		local code = playthrough("--version")
		machine.process.env.PLAYTHROUGH_STOP_ON_EOF = nil
		expect(code).toBe(0)
		expect(stdio.readLine).toHaveBeenCalled()
	end)

	test("a command's exit code is the process's", function()
		local code, out = playthrough("config")
		expect(code).toBe(0)
		expect(out).toContain('specs = "tests"')
		code = playthrough("hooks", "sideways")
		expect(code).toBe(2)
		expect(table.concat(machine.stderr)).toBe("playthrough: hooks takes install or uninstall\n")
	end)
end)
