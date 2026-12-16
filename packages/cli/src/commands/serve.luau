--!strict
-- playthrough serve: lets the Playthrough plugin in an open Studio run the spec files of this
-- project there, against the game as it is open (synced by Rojo), and prints each result here as
-- `playthrough run` does. It also watches the project's files for the plugin's watch mode, opens
-- a spec at a line in your editor, and writes the HTML report of each plugin run. Listens on
-- localhost only. Runs until stopped with Ctrl+C.

local net = require("@lune/net")
local task = require("@lune/task")
local args = require("../util/args")
local config = require("../config/config")
local coverageMap = require("../studio/coverageMap")
local document = require("../report/document")
local embedded = require("../embedded")
local opener = require("../util/opener")
local outputs = require("../output/outputs")
local paths = require("../util/paths")
local server = require("../studio/server")
local site = require("../report/site")
local terminal = require("../output/terminal")
local watch = require("../studio/watch")

return {
	name = "serve",
	usage = "serve",
	summary = "Let the Studio plugin run the specs in an open Studio",
	options = { "config", "port" },
	run = function(parsed: args.Parsed): number
		local settings = config.load(args.text(parsed, "config"))
		outputs.configure(settings)
		local port = args.integer(parsed, "port", settings.serve.port, 1024, 65535)

		-- What the specs and the game are made of: a save in any of these reruns specs in watch mode.
		local roots = { settings.run.specs }
		for _, path in settings.coverage.include do
			table.insert(roots, path)
		end
		local watcher = watch.new(roots)

		-- The results of the plugin's current run, written as a report when it finishes.
		local batch: { any } = {}
		-- The plugin keeps no connection: it is watching while it asks for changes, and has
		-- stopped when it has asked nothing for this many seconds (a run's results count as asking).
		local QUIET = 120
		local watching, quiet = false, 0
		local handle = server.handler(settings, {
			version = embedded.version or "dev",
			onResult = function(result)
				for index, existing in batch do
					if existing.file == result.file then
						table.remove(batch, index)
						break
					end
				end
				if #batch == 0 then
					print(terminal.serveRun())
				end
				table.insert(batch, result)
				terminal.printFile(result)
			end,
			onFinish = function(seconds)
				if #batch == 0 then
					return nil
				end
				local index = site.write(settings.report.folder, document.new("end-to-end", batch, seconds))
				print(terminal.summary(batch, seconds))
				batch = {}
				print(`\n  Report: {index} (open it with playthrough show-report)`)
				return index
			end,
			changes = function(since)
				local found = watcher.changes(since)
				if #found.files > 0 then
					print(terminal.serveChanged(found.files))
				end
				return found
			end,
			open = function(file, line)
				return opener.atLine(paths.native(file), line)
			end,
			coverage = function()
				return coverageMap.build(settings)
			end,
			showReport = function()
				return opener.file(paths.native(paths.join(settings.report.folder, "index.html")))
			end,
		})
		net.serve(port, {
			address = "http://127.0.0.1",
			handleRequest = function(request)
				quiet = 0
				if request.path == "/api/info" then
					print(terminal.serveStatus("connected"))
				elseif request.path == "/api/changes" and not watching then
					watching = true
					print(terminal.serveStatus("watching"))
				end
				return handle({
					method = request.method,
					path = request.path,
					body = request.body,
					query = request.query,
					headers = request.headers,
				})
			end,
		})
		print(terminal.serveHeader(`localhost:{port}`, {
			{ "specs", settings.run.specs },
			{ "project", settings.project },
			{ "watching", table.concat(roots, ", ") },
		}))
		print(terminal.serveStatus("waiting"))
		-- main exits when a command returns, so serve scans for saves here until it is stopped: one
		-- thread, so stopping it leaves nothing running.
		while true do
			task.wait(1)
			pcall(watcher.scan)
			quiet += 1
			if watching and #batch == 0 and quiet > QUIET then
				watching = false
				print(terminal.serveStatus("stopped"))
			end
		end
	end,
}
