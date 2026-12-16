--!strict
-- playthrough.toml: how a project's specs run, measured and reported. Every setting is optional,
-- so a project that keeps the defaults needs no file at all. The settings, their defaults and
-- limits are in options.luau; this reads the file, then the environment (PLAYTHROUGH_STUDIO_WORKERS
-- and the like) over it. Command-line flags go over both, where each command reads them.

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local options = require("./options")

local config = {}

export type Run = {
	specs: string,
	ignore: { string },
	timeout: number,
	retries: number,
	maxFailures: number,
	order: string,
	seed: number,
	trace: string,
}

export type Unit = {
	specs: string,
	ignore: { string },
	retries: number,
	maxFailures: number,
	order: string,
	seed: number,
}

export type Integration = {
	specs: string,
	ignore: { string },
	timeout: number,
	retries: number,
	maxFailures: number,
	order: string,
	seed: number,
	isolate: boolean,
}

export type Studio = {
	path: string?,
	workers: number,
	keepLogs: boolean,
	reuse: boolean,
	headed: boolean,
	swap: { string },
}

export type Coverage = {
	enabled: boolean,
	include: { string },
	exclude: { string },
	lines: number,
	functions: number,
	branches: number,
	perFile: number,
	combine: boolean,
	expressions: boolean,
	formats: { string },
	folder: string?,
	history: number,
	watermarks: { number },
}

export type Report = {
	folder: string,
	history: number,
	open: string,
	title: string?,
	junit: string?,
	json: string?,
}

export type Terminal = { reporter: string, color: string, slow: number, logs: string }

export type Config = {
	project: string,
	builder: string,
	runtime: string,
	run: Run,
	unit: Unit,
	integration: Integration,
	studio: Studio,
	coverage: Coverage,
	report: Report,
	terminal: Terminal,
	ci: { annotations: boolean, summary: boolean, forbidOnly: boolean },
	serve: { port: number },
	-- Where each setting that is not a default came from: "playthrough.toml" or an environment
	-- variable's name, keyed "studio.workers".
	sources: { [string]: string },
}

config.FILE = "playthrough.toml"

-- The defaults, with nothing read. `env` stands in for the process environment in specs.
function config.defaults(): Config
	local loaded = options.defaults()
	loaded.sources = {}
	return loaded :: any
end

-- Reads and checks the file (or `path`), then the environment; a missing file means the defaults.
function config.load(path: string?, env: { [string]: string? }?): Config
	local file = path or config.FILE
	local loaded = config.defaults()
	if fs.isFile(file) then
		local ok, decoded = pcall(serde.decode, "toml" :: any, fs.readFile(file))
		if not ok then
			error(`{file} is not valid TOML: {decoded}`, 0)
		end
		options.apply(decoded :: any, file, loaded :: any, loaded.sources)
	elseif path then
		error(`{file} does not exist: check the path given to --config`, 0)
	end
	options.applyEnv(env or process.env, loaded :: any, loaded.sources)
	return loaded
end

return config
