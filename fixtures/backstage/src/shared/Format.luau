--!strict
-- A pure module the lamp requires by instance.
return function(on: boolean): string
	return if on then "on" else "off"
end
