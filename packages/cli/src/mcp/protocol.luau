--!strict
-- The Model Context Protocol over stdio: JSON-RPC 2.0, one message per line on stdin and stdout
-- (logs go to stderr). Both eras of the protocol are served:
--
--   modern (2026-07-28)  stateless: every request carries its version in
--                        params._meta["io.modelcontextprotocol/protocolVersion"]; server/discover
--                        says what the server supports
--   legacy (2025-11-25 and earlier)  an `initialize` handshake picks the version for the process
--
-- Methods: initialize, server/discover, ping, tools/list, tools/call. Notifications
-- (notifications/initialized, notifications/cancelled) need no answer and get none.
-- https://modelcontextprotocol.io/specification/2026-07-28/basic/versioning

local json = require("./json")

local protocol = {}

protocol.MODERN = { "2026-07-28" }
protocol.LEGACY = { "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05" }

local VERSION_KEY = "io.modelcontextprotocol/protocolVersion"
local SERVER_INFO_KEY = "io.modelcontextprotocol/serverInfo"

-- JSON-RPC's codes, and MCP's for a version it does not serve.
protocol.PARSE_ERROR = -32700
protocol.INVALID_REQUEST = -32600
protocol.METHOD_NOT_FOUND = -32601
protocol.INVALID_PARAMS = -32602
protocol.INTERNAL_ERROR = -32603
protocol.UNSUPPORTED_VERSION = -32022

export type Schema = { [string]: any }

-- One tool: what tools/list shows, and `run`, which returns its answer as text, or a table (sent
-- as JSON and as structured content), or errors with a message the model can act on (a tool
-- execution error).
export type Tool = {
	name: string,
	title: string?,
	description: string,
	input: Schema, -- the properties of the arguments object
	required: { string }?,
	readOnly: boolean?,
	run: (arguments: { [string]: any }, context: any) -> any,
}

export type Server = {
	name: string,
	version: string,
	instructions: string,
	tools: { Tool },
	context: any,
	legacy: string?, -- the version an `initialize` picked for this process
}

local function supported(): { string }
	local all = table.clone(protocol.MODERN)
	table.move(protocol.LEGACY, 1, #protocol.LEGACY, #all + 1, all)
	return all
end

local function errorResponse(id: any, code: number, message: string, data: any?): any
	return { jsonrpc = "2.0", id = id, error = { code = code, message = message, data = data } }
end

-- The arguments checked against a tool's schema: known keys only, each of its type.
local function check(tool: Tool, arguments: { [string]: any }): string?
	for key, value in arguments do
		local property = tool.input[key]
		if not property then
			return `{tool.name} takes no argument {string.format("%q", tostring(key))}`
		end
		local kind = property.type
		local ok = if kind == "string"
			then type(value) == "string"
			elseif kind == "boolean" then type(value) == "boolean"
			elseif kind == "integer" then type(value) == "number" and value % 1 == 0
			elseif kind == "number" then type(value) == "number"
			elseif kind == "array" then type(value) == "table" and (next(value) == nil or value[1] ~= nil)
			else true
		if not ok then
			return `{key} must be a{if kind == "integer" or kind == "array" then "n" else ""} {kind}`
		end
		if kind == "array" then
			for _, item in value do
				if type(item) ~= "string" then
					return `{key} must be a list of strings`
				end
			end
		end
		if property.enum and not table.find(property.enum, value) then
			return `{key} must be one of {table.concat(property.enum, ", ")}`
		end
		if
			kind == "integer"
			and ((property.minimum and value < property.minimum) or (property.maximum and value > property.maximum))
		then
			return `{key} must be from {property.minimum} to {property.maximum}`
		end
	end
	for _, key in (tool.required or {}) :: { string } do
		if arguments[key] == nil then
			return `{tool.name} needs {key}`
		end
	end
	return nil
end

function protocol.listing(tools: { Tool }): { any }
	local list = {}
	for _, tool in tools do
		local properties = json.object()
		for key, property in tool.input do
			properties[key] = property
		end
		table.insert(list, {
			name = tool.name,
			title = tool.title,
			description = tool.description,
			inputSchema = {
				type = "object",
				properties = properties,
				required = if tool.required and #tool.required > 0 then tool.required else nil,
				additionalProperties = false,
			},
			annotations = { readOnlyHint = tool.readOnly == true, openWorldHint = false },
		})
	end
	return list
end

local function call(server: Server, params: any): (any, string?)
	local name = params.name
	local tool: Tool? = nil
	for _, candidate in server.tools do
		if candidate.name == name then
			tool = candidate
		end
	end
	if not tool then
		return nil, `Unknown tool: {tostring(name)}`
	end
	local arguments = params.arguments or {}
	if type(arguments) ~= "table" then
		return { content = { { type = "text", text = "arguments must be an object" } }, isError = true }, nil
	end
	local problem = check(tool, arguments)
	if problem then
		return { content = { { type = "text", text = problem } }, isError = true }, nil
	end
	local ok, value = pcall(tool.run, arguments, server.context)
	if not ok then
		local message = if type(value) == "table" and value.message then value.message else tostring(value)
		return { content = { { type = "text", text = message } }, isError = true }, nil
	end
	if type(value) == "string" then
		return { content = { { type = "text", text = value } }, isError = false }, nil
	end
	return { content = { { type = "text", text = json.encode(value) } }, structuredContent = value, isError = false },
		nil
end

-- The response to one message, or nil when it needs none (a notification, or a response).
function protocol.handle(server: Server, message: any): any?
	if type(message) ~= "table" or message[1] ~= nil then
		return errorResponse(
			nil,
			protocol.INVALID_REQUEST,
			"expected one JSON-RPC 2.0 message (batches are not supported)"
		)
	end
	local id, method: any = message.id, message.method
	if method == nil and id ~= nil and (message.result ~= nil or message.error ~= nil) then
		return nil -- a response to a request this server never sends
	end
	if message.jsonrpc ~= "2.0" or type(method) ~= "string" then
		return if id ~= nil then errorResponse(id, protocol.INVALID_REQUEST, "not a JSON-RPC 2.0 request") else nil
	end
	if id == nil then
		return nil -- notifications: initialized, cancelled; nothing to answer
	end
	local params = if type(message.params) == "table" then message.params else {}

	local result: any = nil
	if method == "initialize" then
		local asked = params.protocolVersion
		local chosen = if type(asked) == "string" and table.find(protocol.LEGACY, asked)
			then asked
			else protocol.LEGACY[1]
		server.legacy = chosen
		result = {
			protocolVersion = chosen,
			capabilities = { tools = json.object() },
			serverInfo = { name = server.name, version = server.version },
			instructions = server.instructions,
		}
	else
		local meta = if type(params._meta) == "table" then params._meta else {}
		local version = meta[VERSION_KEY]
		local pingRequest = method == "ping" -- answered without _meta, as clients ping before anything else
		if version ~= nil and not table.find(supported(), version) then
			return errorResponse(
				id,
				protocol.UNSUPPORTED_VERSION,
				"Unsupported protocol version",
				{ supported = supported(), requested = version }
			)
		elseif version == nil and not server.legacy and not pingRequest then
			return errorResponse(
				id,
				protocol.INVALID_PARAMS,
				`missing params._meta["{VERSION_KEY}"] (send initialize first to use an earlier protocol version; this server supports {table.concat(
					supported(),
					", "
				)})`
			)
		end
		if method == "server/discover" then
			result = {
				supportedVersions = supported(),
				capabilities = { tools = json.object() },
				instructions = server.instructions,
			}
		elseif method == "ping" then
			result = json.object()
		elseif method == "tools/list" then
			result = { tools = protocol.listing(server.tools) }
		elseif method == "tools/call" then
			local called, problem = call(server, params)
			if not called then
				return errorResponse(id, protocol.INVALID_PARAMS, problem :: string)
			end
			result = called
		else
			return errorResponse(id, protocol.METHOD_NOT_FOUND, `Method not found: {method}`)
		end
		if version ~= nil and table.find(protocol.MODERN, version) then
			result._meta = { [SERVER_INFO_KEY] = { name = server.name, version = server.version } }
		end
	end
	result.resultType = "complete"
	return { jsonrpc = "2.0", id = id, result = result }
end

-- The answer to one line of input, as a line to write (nil: write nothing).
function protocol.line(server: Server, text: string): string?
	if string.match(text, "^%s*$") then
		return nil
	end
	local ok, message = pcall(json.decode, text)
	local response = if ok
		then protocol.handle(server, message)
		else errorResponse(nil, protocol.PARSE_ERROR, "Parse error: not JSON")
	return if response then json.encode(response) else nil
end

return protocol
