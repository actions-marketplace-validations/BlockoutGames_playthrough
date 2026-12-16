--!strict
-- A module that talks to the OS, for mock.spec.luau.
local process = require("@lune/process")
local Greeting = require("./Greeting")

return function(): string
	local result = process.exec("hostname")
	return if result.ok then Greeting.hello((string.gsub(result.stdout, "%s+$", ""))) else "no host"
end
