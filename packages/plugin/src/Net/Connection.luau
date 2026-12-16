--!strict
-- Talks to `playthrough serve` over HTTP on localhost: the spec files, the harness to put in the
-- open place, each result to print in the terminal, the files that changed (watch mode), the last
-- coverage, opening a spec in the editor or the HTML report in the browser, and saving a
-- recording as a spec on disk.

local HttpService = game:GetService("HttpService")
local Types = require("../Model/Types")

local Connection = {}

Connection.DEFAULT_ADDRESS = "localhost:34873"

export type Node = { className: string, name: string, source: string?, children: { Node } }
export type Harness = { folder: Node, server: Node, client: Node }
export type Connection = {
	info: () -> { version: string, project: string, report: string? },
	specs: () -> { Types.Spec },
	harness: () -> Harness,
	report: (result: any) -> (),
	finish: (seconds: number) -> string?,
	changes: (since: number) -> Types.Changes,
	coverage: () -> Types.Coverage,
	open: (file: string, line: number?) -> boolean,
	showReport: () -> boolean,
	saveSpec: (source: string) -> string, -- the new spec file, from the project
}

function Connection.new(address: string): Connection
	local base = if string.match(address, "^https?://") then address else `http://{address}`
	local function request(method: string, path: string, body: any?): any
		local response = HttpService:RequestAsync({
			Url = base .. path,
			Method = method,
			-- serve refuses a POST without this header, so no web page can drive it.
			Headers = { ["Content-Type"] = "application/json", ["X-Playthrough"] = "1" },
			Body = if body ~= nil then HttpService:JSONEncode(body) else nil,
		})
		local decoded = if response.Body ~= "" then HttpService:JSONDecode(response.Body) else nil
		if not response.Success then
			local reason = if type(decoded) == "table" and decoded.error then decoded.error else response.StatusMessage
			error(`playthrough serve: {reason}`, 0)
		end
		return decoded
	end
	return {
		info = function()
			return request("GET", "/api/info")
		end,
		specs = function()
			return request("GET", "/api/specs")
		end,
		harness = function()
			return request("GET", "/api/harness")
		end,
		report = function(result: any)
			request("POST", "/api/results", result)
		end,
		finish = function(seconds: number): string?
			local answer = request("POST", "/api/finish", { seconds = seconds })
			return if type(answer) == "table" then answer.report else nil
		end,
		changes = function(since: number): Types.Changes
			return request("GET", `/api/changes?since={since}`)
		end,
		coverage = function(): Types.Coverage
			return request("GET", "/api/coverage")
		end,
		open = function(file: string, line: number?): boolean
			request("POST", "/api/open", { file = file, line = line })
			return true
		end,
		showReport = function(): boolean
			request("POST", "/api/show-report", {})
			return true
		end,
		saveSpec = function(source: string): string
			return request("POST", "/api/save-spec", { source = source }).file
		end,
	}
end

return Connection
