--!strict
-- Looks straight down from `origin`, past the parts in `ignored`.
return function(origin: Vector3, ignored: { Instance }): RaycastResult?
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = ignored
	return workspace:Raycast(origin, Vector3.new(0, -20, 0), params)
end
