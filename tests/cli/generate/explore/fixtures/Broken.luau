--!strict
-- A module for the test generator's specs: an object that cannot be made.
local Broken = {}
Broken.__index = Broken

function Broken.new(): never
	error("cannot build")
end

function Broken:use(): number
	return 1
end

return Broken
