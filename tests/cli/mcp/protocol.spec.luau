--!strict
-- The MCP protocol: both eras' handshakes, tools/list and tools/call, and the errors a client can
-- meet, with a stand-in tool.
local Playthrough = require("../../../packages/runtime/src")
local json = require("../../../packages/cli/src/mcp/json")
local protocol = require("../../../packages/cli/src/mcp/protocol")
local test, expect = Playthrough.test, Playthrough.expect

local META = {
	["io.modelcontextprotocol/protocolVersion"] = "2026-07-28",
	["io.modelcontextprotocol/clientCapabilities"] = {},
}

local function server(): protocol.Server
	return {
		name = "playthrough",
		version = "test",
		instructions = "how to use it",
		context = { greeting = "hello" },
		tools = {
			{
				name = "greet",
				description = "Greets",
				input = { name = { type = "string" }, times = { type = "integer", minimum = 1, maximum = 3 } },
				required = { "name" },
				readOnly = true,
				run = function(arguments, context)
					if arguments.name == "boom" then
						error("it broke", 0)
					end
					return { text = `{context.greeting} {arguments.name}`, times = arguments.times }
				end,
			},
		},
	}
end

-- One request in, one decoded response out, through the same text path stdin takes.
local function ask(target: protocol.Server, message: any): any
	local line = protocol.line(target, json.encode(message))
	return if line then json.decode(line) else nil
end

local function call(target: protocol.Server, name: string, arguments: any): any
	return ask(target, {
		jsonrpc = "2.0",
		id = 9,
		method = "tools/call",
		params = { name = name, arguments = arguments, _meta = META },
	})
end

return Playthrough.spec(function()
	test("a legacy client's initialize picks its version, and later requests need no _meta", function()
		local target = server()
		local answer = ask(target, {
			jsonrpc = "2.0",
			id = 1,
			method = "initialize",
			params = { protocolVersion = "2025-06-18", capabilities = {}, clientInfo = { name = "c", version = "1" } },
		})
		expect(answer.id).toBe(1)
		expect(answer.result.protocolVersion).toBe("2025-06-18")
		expect(answer.result.serverInfo).toEqual({ name = "playthrough", version = "test" })
		expect(answer.result.instructions).toBe("how to use it")
		expect(protocol.line(target, json.encode({ jsonrpc = "2.0", method = "notifications/initialized" }))).toBeNil()
		local listed = ask(target, { jsonrpc = "2.0", id = 2, method = "tools/list" })
		expect(listed.result.tools[1].name).toBe("greet")
	end)

	test("initialize with an unknown version gets the newest legacy one", function()
		local answer = ask(
			server(),
			{ jsonrpc = "2.0", id = 1, method = "initialize", params = { protocolVersion = "2099-01-01" } }
		)
		expect(answer.result.protocolVersion).toBe(protocol.LEGACY[1])
	end)

	test("capabilities.tools is an empty object, not a list", function()
		local line = protocol.line(
			server(),
			json.encode({ jsonrpc = "2.0", id = 1, method = "initialize", params = {} })
		) :: string
		expect((string.find(line, '"tools":{}', 1, true))).toBeTruthy()
	end)

	test("server/discover lists the versions, and modern results carry resultType and serverInfo", function()
		local answer =
			ask(server(), { jsonrpc = "2.0", id = "d", method = "server/discover", params = { _meta = META } })
		expect(answer.id).toBe("d")
		expect(answer.result.resultType).toBe("complete")
		expect(answer.result.supportedVersions[1]).toBe("2026-07-28")
		expect(answer.result.supportedVersions).toContain("2025-11-25")
		expect(answer.result._meta["io.modelcontextprotocol/serverInfo"].name).toBe("playthrough")
	end)

	test("tools/list gives each tool's schema, closed to other arguments", function()
		local answer = ask(server(), { jsonrpc = "2.0", id = 3, method = "tools/list", params = { _meta = META } })
		local tool = answer.result.tools[1]
		expect(tool.inputSchema.type).toBe("object")
		expect(tool.inputSchema.additionalProperties).toBe(false)
		expect(tool.inputSchema.required).toEqual({ "name" })
		expect(tool.inputSchema.properties.name).toEqual({ type = "string" })
		expect(tool.annotations.readOnlyHint).toBe(true)
	end)

	test("tools/call returns the result as text and as structured content", function()
		local answer = call(server(), "greet", { name = "Ada", times = 2 })
		expect(answer.result.isError).toBe(false)
		expect(answer.result.structuredContent).toEqual({ text = "hello Ada", times = 2 })
		expect(json.decode(answer.result.content[1].text)).toEqual({ text = "hello Ada", times = 2 })
	end)

	test("bad arguments and a failing tool are tool errors the model can read", function()
		local target = server()
		local missing = call(target, "greet", {})
		expect(missing.result.isError).toBe(true)
		expect(missing.result.content[1].text).toBe("greet needs name")
		expect(call(target, "greet", { name = 3 }).result.content[1].text).toBe("name must be a string")
		expect(call(target, "greet", { name = "a", times = 9 }).result.content[1].text).toBe(
			"times must be from 1 to 3"
		)
		expect(call(target, "greet", { name = "a", other = 1 }).result.content[1].text).toMatch("takes no argument")
		local broken = call(target, "greet", { name = "boom" })
		expect(broken.result.isError).toBe(true)
		expect(broken.result.content[1].text).toBe("it broke")
	end)

	test("protocol errors: unknown tool, unknown method, version, missing _meta, bad JSON", function()
		local target = server()
		expect(call(target, "nope", {}).error.code).toBe(protocol.INVALID_PARAMS)
		expect(ask(target, { jsonrpc = "2.0", id = 4, method = "nope", params = { _meta = META } }).error.code).toBe(
			protocol.METHOD_NOT_FOUND
		)
		local old = ask(target, {
			jsonrpc = "2.0",
			id = 5,
			method = "tools/list",
			params = { _meta = { ["io.modelcontextprotocol/protocolVersion"] = "1900-01-01" } },
		})
		expect(old.error.code).toBe(protocol.UNSUPPORTED_VERSION)
		expect(old.error.data.requested).toBe("1900-01-01")
		expect(old.error.data.supported).toContain("2026-07-28")
		expect(ask(target, { jsonrpc = "2.0", id = 6, method = "tools/list" }).error.code).toBe(protocol.INVALID_PARAMS)
		expect(json.decode(protocol.line(target, "{nope") :: string).error.code).toBe(protocol.PARSE_ERROR)
		expect(ask(target, { { jsonrpc = "2.0", id = 7, method = "ping" } }).error.code).toBe(protocol.INVALID_REQUEST)
		expect(protocol.line(target, "   ")).toBeNil()
	end)

	test("ping answers without _meta, and a response from the client is ignored", function()
		local target = server()
		expect(ask(target, { jsonrpc = "2.0", id = 8, method = "ping" }).result.resultType).toBe("complete")
		expect(ask(target, { jsonrpc = "2.0", id = 8, result = {} })).toBeNil()
	end)

	test("the encoder writes NaN as null, keeps whole numbers whole and escapes strings", function()
		expect(json.encode({ a = 0 / 0, b = 3, c = 0.5, d = 'say "hi"\n', e = {}, f = json.object() })).toBe(
			'{"a":null,"b":3,"c":0.5,"d":"say \\"hi\\"\\n","e":[],"f":{}}'
		)
		-- A hole in a list is null, a table keyed from 2 is an object, and anything else its name.
		local holed: { any } = { 1, nil, 3 }
		expect(json.encode(holed)).toBe("[1,null,3]")
		expect(json.encode({ [2] = "two" })).toBe('{"2":"two"}')
		expect(json.encode(print)).toMatch('^"function: ')
	end)
end)
