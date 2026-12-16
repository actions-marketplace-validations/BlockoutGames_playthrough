--!strict
-- A module for the test generator's specs that is one function.
return function(on: boolean): string
	return if on then "on" else "off"
end
