--!strict
local Playthrough = require("../../../packages/runtime/src")
local fs = require("@lune/fs")
local args = require("../../../packages/cli/src/util/args")
local changed = require("../../../packages/cli/src/specs/changed")
local discover = require("../../../packages/cli/src/specs/discover")
local hooks = require("../../../packages/cli/src/commands/hooks") :: any
local test, expect, describe = Playthrough.test, Playthrough.expect, Playthrough.describe

local FOLDER = ".playthrough/work/test-changed"

local function spec(name: string, text: string): discover.SpecFile
	if not fs.isDir(FOLDER) then
		fs.writeDir(FOLDER)
	end
	local file = `{FOLDER}/{name}`
	fs.writeFile(file, text)
	return { file = file, path = { name } }
end

return Playthrough.spec(function()
	describe("--only-changed", function()
		test("asks git what changed, and says when no spec is left to run", function()
			local never: any = { { file = "tests/zzz-never.spec.luau", path = {} } }
			local all, none = changed.apply(never, nil)
			expect(all).toBe(never)
			expect(none).toBeNil()
			local kept, line = changed.apply(never, true)
			expect(#kept).toBe(0)
			expect(line).toBe("No spec file changed since HEAD, or names a changed module: nothing to run.")
			expect(select(2, changed.apply(never, "HEAD~0"))).toBe(
				"No spec file changed since HEAD~0, or names a changed module: nothing to run."
			)
			expect(function()
				changed.apply(never, "no-such-ref-xyz")
			end).toThrow("--only-changed needs git: git merge-base no-such-ref-xyz HEAD failed")
		end)

		test("a new file git does not track yet counts as changed", function()
			local file = "tests/cli/specs/changed-probe.txt"
			fs.writeFile(file, "new")
			local ok, kept, line = pcall(changed.apply, { { file = file, path = {} } } :: any, true)
			fs.removeFile(file)
			expect(ok).toBe(true)
			expect(#kept).toBe(1)
			expect(line).toBeNil()
		end)

		test("a module goes by its file name, an init file by its folder", function()
			expect(changed.moduleName("src/shared/Shop.luau")).toBe("Shop")
			expect(changed.moduleName("src/server/Game.server.luau")).toBe("Game")
			expect(changed.moduleName("src/shared/Inventory/init.luau")).toBe("Inventory")
			expect(changed.moduleName("README.md")).toBe(nil)
		end)

		test("keeps the specs that changed and those that name a changed module", function()
			local shop = spec("Shop.spec.luau", 'local Shop = require("../src/Shop")')
			local coins = spec("Coins.spec.luau", "local Coins = require(script.Parent.Coins)")
			local other = spec("Other.spec.luau", "local ShopKeeper = require(script.Parent.ShopKeeper)")
			local all = { shop, coins, other }
			local kept = changed.select(all, { "src/Shop.luau" })
			expect(#kept).toBe(1)
			expect(kept[1].file).toBe(shop.file)
			kept = changed.select(all, { coins.file })
			expect(#kept).toBe(1)
			expect(kept[1].file).toBe(coins.file)
			expect(#changed.select(all, { "docs/notes.md" })).toBe(0)
		end)

		test("keeps a spec that holds a changed source's path", function()
			local loads = spec("Loads.spec.luau", 'local Shop = runtime.load("src/server/Shop.luau")')
			local other = spec("Other.spec.luau", 'runtime.load("src/server/ShopKeeper.luau")')
			local kept = changed.select({ loads, other }, { "src/server/Shop.luau" })
			expect(#kept).toBe(1) -- ShopKeeper's path does not hold Shop's
			expect(kept[1].file).toBe(loads.file)
			kept = changed.select({ loads }, { "src/server/Bank.luau" })
			expect(#kept).toBe(0)
		end)

		test("a changed spec does not count as a module other specs name", function()
			local a = spec("A.spec.luau", "-- mentions B.spec")
			local b = spec("B.spec.luau", "")
			local kept = changed.select({ a, b }, { b.file })
			expect(#kept).toBe(1)
			expect(kept[1].file).toBe(b.file)
		end)

		test("the flag is true alone and takes a ref with =", function()
			expect(args.parse({ "test", "--only-changed" }).flags["only-changed"]).toBe(true)
			expect(args.parse({ "test", "--only-changed=origin/main" }).flags["only-changed"]).toBe("origin/main")
			local parsed = args.parse({ "test", "--only-changed", "shop" })
			expect(parsed.flags["only-changed"]).toBe(true)
			expect(parsed.positional).toEqual({ "shop" })
		end)
	end)

	describe("hooks", function()
		local scripts = { ["pre-commit"] = "#!/bin/sh\n# playthrough-hook\nplaythrough test --only-changed\n" }

		test("install writes the hooks and uninstall removes only its own", function()
			local folder = `{FOLDER}/hooks-mine`
			if fs.isDir(folder) then
				fs.removeDir(folder)
			end
			expect(table.concat(hooks.install(folder, scripts), "\n")).toContain("pre-commit: installed")
			expect(fs.readFile(`{folder}/pre-commit`)).toContain("# playthrough-hook")
			expect(table.concat(hooks.uninstall(folder, scripts), "\n")).toContain("pre-commit: removed")
			expect(fs.isFile(`{folder}/pre-commit`)).toBe(false)
		end)

		test("a hook someone else wrote is never overwritten or removed", function()
			local folder = `{FOLDER}/hooks-theirs`
			if not fs.isDir(folder) then
				fs.writeDir(folder)
			end
			fs.writeFile(`{folder}/pre-commit`, "#!/bin/sh\nnpm test\n")
			expect(table.concat(hooks.install(folder, scripts), "\n")).toContain("left as it is")
			expect(#hooks.uninstall(folder, scripts)).toBe(0)
			expect(fs.readFile(`{folder}/pre-commit`)).toBe("#!/bin/sh\nnpm test\n")
		end)

		test("in the repository, the scripts are read from packages/git/hooks", function()
			local found = hooks.scripts()
			expect(found["pre-commit"]).toContain("# playthrough-hook")
			expect(found["pre-push"]).toContain("# playthrough-hook")
		end)
	end)
end)
