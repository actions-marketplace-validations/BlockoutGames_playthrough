--!strict
-- Backstage (packages/backstage) as Playthrough's unit specs get it: Playthrough.backstage() and
-- Playthrough.cloud(). A stage loads project code through the run's loader (the run's runtime,
-- coverage's instrumented sources, _G and the spec's stubGlobal stubs), and its cloud keeps the runtime's DataStores, the
-- stores integration specs get.

local DataStores = require("../../../runtime/src/Server/DataStores")
local backstage = require("../../../backstage/src")
local loader = require("./loader")
local sourcemap = require("./sourcemap")

local stage = {}

export type Context = {
	runtime: string,
	runtimeFiles: { [string]: string }?,
	replace: { [string]: string }?,
	globals: { [any]: any }?,
	tree: sourcemap.Tree?,
	treeProblem: string?,
	stubs: (() -> { [string]: any })?, -- the run's Playthrough.stubGlobal stubs, for stage modules too
}

-- A stage for `context` (the unit run's); `Mock` and `Timers` are the runtime's the spec loaded.
function stage.new(context: Context, given: any, Mock: any, Timers: any): any
	return backstage.new({
		tree = context.tree,
		DataStores = DataStores,
		modules = function(tree: sourcemap.Tree, environment: { [string]: any }): backstage.Modules
			return loader.new({
				runtime = context.runtime,
				runtimeFiles = context.runtimeFiles,
				replace = context.replace,
				globals = context.globals,
				tree = tree,
				treeProblem = context.treeProblem,
				environment = environment,
				stubs = context.stubs,
				preread = true,
			})
		end,
	}, given, Mock, Timers)
end

function stage.cloud(options: { frameRate: number?, now: any }?): any
	return backstage.cloud(DataStores, options and options.frameRate, options and options.now)
end

return stage
