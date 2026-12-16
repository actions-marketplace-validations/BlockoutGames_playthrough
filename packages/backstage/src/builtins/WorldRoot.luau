--!strict
-- The world's spatial queries in a stage, on Workspace and every WorldRoot (a WorldModel) over the
-- BaseParts under it, and the collision groups they filter by. Keeps: Raycast (a RaycastResult:
-- Instance, Position, Normal, Distance, Material); Blockcast and Spherecast (a part the cast starts
-- inside is not reported, as on Roblox, nor one a ray starts inside); GetPartBoundsInBox and
-- GetPartBoundsInRadius (by each part's world bounding box); GetPartsInPart (by the parts' shapes);
-- RaycastParams and OverlapParams: FilterType and FilterDescendantsInstances, CollisionGroup,
-- RespectCanCollide, MaxParts, and a part with CanCollide and CanQuery both off is never found;
-- collision groups on WorldRoot and PhysicsService (Register, Unregister, IsRegistered,
-- GetRegistered, GetMax: 32, SetCollidable, AreCollidable); and stage:physics, a move made by
-- physics: no change events (Roblox fires neither Changed nor GetPropertyChangedSignal for one),
-- Touched and TouchEnded on both parts as contact starts and ends (CanTouch on both, not both
-- Anchored, in Workspace).
-- Geometry, as Roblox shapes parts: a ball (Shape Ball, of the smallest side), a cylinder (Shape
-- Cylinder, along X, as wide as the smaller of Y and Z), a wedge (WedgePart or Shape Wedge, rising
-- to the back), a corner wedge (CornerWedgePart or Shape CornerWedge, rising to its corner at +X,
-- +Y, -Z), else the part's box: its CFrame and Size. A MeshPart or union is its box, which is all
-- Roblox reads with CollisionFidelity Box; for Hull, Default or PreciseConvexDecomposition the
-- stage cannot read the mesh, so a spec gives the pieces Roblox would (stage:collision). Overlap
-- counts touching. Exact but for: a cylinder against a box, a wedge or a cylinder (a 32-sided
-- prism inside it, within half a percent of its radius; a ray or a ball meets the cylinder
-- itself); and where a Blockcast touches (Position is the point of the hit solid nearest the
-- cast's center as it touches). Casts hit terrain's cells (Terrain.luau). Does not claim a
-- physics simulation, Shapecast, the older FindPartOnRay family, or Roblox's length limits on a
-- cast.
-- A broad phase skips each part whose box (by its CFrame and Size, read at the query, so never out
-- of step) is apart from the query's box, before the exact tests, which were nine tenths of a cast.

local roblox: any = require("@lune/roblox")
local Engine = require("../engine")
local Terrain = require("./Terrain")
local datatypes = require("../datatypes")

local MAX_GROUPS = 32
local PHYSICAL = { CFrame = true, Position = true, AssemblyLinearVelocity = true, AssemblyAngularVelocity = true }
local PHYSICAL_LIST = "CFrame, Position, AssemblyLinearVelocity and AssemblyAngularVelocity"
local RESULT = table.freeze({ __type = "RaycastResult" })
local Vector3, CFrame = roblox.Vector3, roblox.CFrame

-- A cylinder against a box or a wedge is the prism of this many sides inside it.
local SIDES = 32

-- How far apart two boxes may be and still go to the exact tests: more than any of their
-- tolerances (a ball's cast touches within 1e-4).
local PAD = 1e-3

-- A shape in the world: a convex solid ("poly": a box, a wedge, a corner wedge, a cylinder's
-- prism, or a ray's one point), a "ball", or a "cylinder" (along its CFrame's X axis). `half` is
-- the box it fills. A poly has its corners and each face's corners in order; the rest (each
-- face's outward normal, and the face normals and edge directions without parallels) is worked
-- out the first time it is needed.
type Shape = {
	kind: string,
	cf: any,
	half: any,
	radius: number?,
	verts: { any }?,
	faces: { { number } }?,
	box: boolean?,
	normals: { any }?,
	axes: { any }?,
	edges: { any }?,
	prism: Shape?,
}

-- Unit corners and faces of the polys parts are made of, in the part's own space: a WedgePart
-- rises to the back (+Z), a CornerWedgePart to its corner at +X, +Y, -Z.
local TEMPLATES = {
	Block = {
		verts = {
			Vector3.new(-1, -1, -1),
			Vector3.new(1, -1, -1),
			Vector3.new(1, 1, -1),
			Vector3.new(-1, 1, -1),
			Vector3.new(-1, -1, 1),
			Vector3.new(1, -1, 1),
			Vector3.new(1, 1, 1),
			Vector3.new(-1, 1, 1),
		},
		faces = { { 1, 2, 3, 4 }, { 5, 6, 7, 8 }, { 1, 2, 6, 5 }, { 4, 3, 7, 8 }, { 1, 4, 8, 5 }, { 2, 3, 7, 6 } },
	},
	Wedge = {
		verts = {
			Vector3.new(-1, -1, -1),
			Vector3.new(1, -1, -1),
			Vector3.new(-1, -1, 1),
			Vector3.new(1, -1, 1),
			Vector3.new(-1, 1, 1),
			Vector3.new(1, 1, 1),
		},
		faces = { { 1, 2, 4, 3 }, { 3, 4, 6, 5 }, { 1, 2, 6, 5 }, { 1, 3, 5 }, { 2, 4, 6 } },
	},
	CornerWedge = {
		verts = {
			Vector3.new(1, 1, -1),
			Vector3.new(1, -1, 1),
			Vector3.new(-1, -1, 1),
			Vector3.new(-1, -1, -1),
			Vector3.new(1, -1, -1),
		},
		faces = { { 2, 3, 4, 5 }, { 1, 2, 5 }, { 1, 4, 5 }, { 1, 2, 3 }, { 1, 3, 4 } },
	},
}

-- A solid of `kind` (a PartType's name) at `cf` filling `size`, as Roblox shapes a part: a ball
-- of the smallest side, a cylinder along X as wide as the smaller of Y and Z.
local function solid(kind: string, cf: any, size: any): Shape
	if kind == "Ball" then
		local radius = math.min(size.X, size.Y, size.Z) / 2
		return { kind = "ball", cf = cf, half = Vector3.one * radius, radius = radius }
	elseif kind == "Cylinder" then
		local radius = math.min(size.Y, size.Z) / 2
		return { kind = "cylinder", cf = cf, half = Vector3.new(size.X / 2, radius, radius), radius = radius }
	end
	local template = TEMPLATES[kind] or TEMPLATES.Block
	local half = size / 2
	local verts = {}
	for index, corner in template.verts do
		verts[index] = cf:PointToWorldSpace(corner * half)
	end
	return { kind = "poly", cf = cf, half = half, verts = verts, faces = template.faces, box = kind == "Block" }
end

local function parallel(list: { any }, direction: any): boolean
	for _, other in list do
		if math.abs(other:Dot(direction)) > 1 - 1e-9 then
			return true
		end
	end
	return false
end

-- A poly with its normals, axes and edges.
local function prepared(shape: Shape): Shape
	if shape.axes then
		return shape
	end
	local verts, faces = shape.verts :: { any }, shape.faces :: { { number } }
	local centroid = Vector3.zero
	for _, corner in verts do
		centroid += corner
	end
	centroid /= #verts
	local normals, axes, edges = {}, {}, {}
	for index, face in faces do
		local a = verts[face[1]]
		local normal = (verts[face[2]] - a):Cross(verts[face[3]] - a).Unit
		normal = if normal:Dot(a - centroid) < 0 then -normal else normal
		normals[index] = normal
		if not parallel(axes, normal) then
			table.insert(axes, normal)
		end
		for at, corner in face do
			local edge = (verts[face[at % #face + 1]] - verts[corner]).Unit
			if not parallel(edges, edge) then
				table.insert(edges, edge)
			end
		end
	end
	shape.normals, shape.axes, shape.edges = normals, axes, edges
	return shape
end

-- A shape as a poly: a ray's point, or a cylinder's prism.
local function polyOf(shape: Shape): Shape
	if shape.kind == "poly" then
		return shape
	elseif shape.kind == "ball" then
		return { kind = "poly", cf = shape.cf, half = shape.half, verts = { shape.cf.Position }, faces = {} }
	end
	if shape.prism == nil then
		local cf, length, radius = shape.cf, shape.half.X, shape.radius :: number
		local verts, faces, cap, far = {}, {}, {}, {}
		for side = 1, SIDES do
			local angle = side / SIDES * 2 * math.pi
			local y, z = math.cos(angle) * radius, math.sin(angle) * radius
			verts[side] = cf:PointToWorldSpace(Vector3.new(length, y, z))
			verts[SIDES + side] = cf:PointToWorldSpace(Vector3.new(-length, y, z))
			local next = side % SIDES + 1
			table.insert(faces, { side, next, SIDES + next, SIDES + side })
			table.insert(cap, side)
			table.insert(far, SIDES + side)
		end
		table.insert(faces, cap)
		table.insert(faces, far)
		shape.prism = { kind = "poly", cf = cf, half = shape.half, verts = verts, faces = faces }
	end
	return shape.prism :: Shape
end

-- How far a box reaches along `axis` from its center.
local function reach(cf: any, half: any, axis: any): number
	return half.X * math.abs(cf.RightVector:Dot(axis))
		+ half.Y * math.abs(cf.UpVector:Dot(axis))
		+ half.Z * math.abs(cf.LookVector:Dot(axis))
end

local function project(shape: Shape, axis: any): (number, number)
	local low, high = math.huge, -math.huge
	for _, corner in shape.verts :: { any } do
		local along = corner:Dot(axis)
		low, high = math.min(low, along), math.max(high, along)
	end
	return low, high
end

local function closestOnBox(point: any, box: Shape): any
	local cf, half = box.cf, box.half
	local l = cf:PointToObjectSpace(point)
	return cf:PointToWorldSpace(
		Vector3.new(
			math.clamp(l.X, -half.X, half.X),
			math.clamp(l.Y, -half.Y, half.Y),
			math.clamp(l.Z, -half.Z, half.Z)
		)
	)
end

-- The point of a poly or a cylinder nearest `point` (`point` itself inside it).
local function closestOn(point: any, shape: Shape): any
	if shape.kind == "cylinder" then
		local l = shape.cf:PointToObjectSpace(point)
		local radial = Vector3.new(0, l.Y, l.Z)
		if radial.Magnitude > shape.radius :: number then
			radial = radial.Unit * shape.radius
		end
		local along = math.clamp(l.X, -shape.half.X, shape.half.X)
		return shape.cf:PointToWorldSpace(Vector3.new(along, radial.Y, radial.Z))
	elseif shape.box then
		return closestOnBox(point, shape)
	end
	prepared(shape)
	local verts, faces, normals = shape.verts :: { any }, shape.faces :: { { number } }, shape.normals :: { any }
	local function within(at: any): boolean
		for index, face in faces do
			if (at - verts[face[1]]):Dot(normals[index]) > 1e-6 then
				return false
			end
		end
		return true
	end
	if within(point) then
		return point
	end
	-- On a face it is above, or else on an edge.
	local best, distance = point, math.huge
	for index, face in faces do
		local height = (point - verts[face[1]]):Dot(normals[index])
		local onFace = point - normals[index] * height
		if height > 0 and height < distance and within(onFace) then
			best, distance = onFace, height
		end
		for at, corner in face do
			local a, b = verts[corner], verts[face[at % #face + 1]]
			local along = math.clamp((point - a):Dot(b - a) / (b - a):Dot(b - a), 0, 1)
			local onEdge = a + (b - a) * along
			if (point - onEdge).Magnitude < distance then
				best, distance = onEdge, (point - onEdge).Magnitude
			end
		end
	end
	return best
end

-- Poly `a` moving by `v` (over t from 0 to 1) against poly `b`, by separating axes: the t it first
-- touches and the normal of `b` it meets, or nil when it never does. With `v` zero, t is -inf when
-- they overlap.
local function sweepPolys(a: Shape, v: any, b: Shape): (number?, any)
	prepared(a)
	prepared(b)
	local axes = table.clone(a.axes :: { any })
	table.move(b.axes :: { any }, 1, #(b.axes :: { any }), #axes + 1, axes)
	for _, x in a.edges :: { any } do
		for _, y in b.edges :: { any } do
			local cross = x:Cross(y)
			if cross.Magnitude > 1e-6 then
				table.insert(axes, cross.Unit)
			end
		end
	end
	local enter, leave, normal = -math.huge, math.huge, nil
	for _, axis in axes do
		local lowA, highA = project(a, axis)
		local lowB, highB = project(b, axis)
		local speed = v:Dot(axis)
		if math.abs(speed) < 1e-9 then
			if highA < lowB or lowA > highB then
				return nil
			end
		else
			local first, last = (lowB - highA) / speed, (highB - lowA) / speed
			if first > last then
				first, last = last, first
			end
			if first > enter then
				enter, normal = first, if speed > 0 then -axis else axis
			end
			leave = math.min(leave, last)
			if enter > leave then
				return nil
			end
		end
	end
	return enter, normal
end

-- A ray from `from` along `v` against a cylinder: the t it enters and the normal there, or nil.
local function rayCylinder(from: any, v: any, cylinder: Shape): (number?, any)
	local cf, length, radius = cylinder.cf, cylinder.half.X, cylinder.radius :: number
	local o, d = cf:PointToObjectSpace(from), cf:VectorToObjectSpace(v)
	local enter, leave, normal = -math.huge, math.huge, nil
	if math.abs(d.X) < 1e-9 then
		if math.abs(o.X) > length then
			return nil
		end
	else
		local first, last = (-length - o.X) / d.X, (length - o.X) / d.X
		enter, leave, normal = math.min(first, last), math.max(first, last), cf.RightVector * -math.sign(d.X)
	end
	local a, b = d.Y * d.Y + d.Z * d.Z, o.Y * d.Y + o.Z * d.Z
	local c = o.Y * o.Y + o.Z * o.Z - radius * radius
	if a < 1e-12 then
		if c > 0 then
			return nil
		end
	else
		local discriminant = b * b - a * c
		if discriminant < 0 then
			return nil
		end
		local first, last = (-b - math.sqrt(discriminant)) / a, (-b + math.sqrt(discriminant)) / a
		if first > enter then
			local at = o + d * first
			enter, normal = first, cf:VectorToWorldSpace(Vector3.new(0, at.Y, at.Z).Unit)
		end
		leave = math.min(leave, last)
	end
	if enter > leave then
		return nil
	end
	return enter, normal
end

-- A ball of `radius` from `center` moving by `v` against a poly or a cylinder, stepping by the
-- gap left (never past the touch): the t it touches, or nil when it misses or starts inside.
local function advance(center: any, v: any, radius: number, shape: Shape): number?
	local t, speed = 0, v.Magnitude
	for _ = 1, 1000 do
		local at = center + v * t
		local gap = (at - closestOn(at, shape)).Magnitude - radius
		if gap < 1e-4 then
			return if t > 0 or gap > 0 then t else nil
		end
		t += gap / speed
		if t > 1 then
			break
		end
	end
	return nil
end

-- `cast` (a box, a ball, or a ray: a ball of radius 0) moving by `v` against `target`: the t it
-- touches, the normal there and the point, or nil.
local function sweep(cast: Shape, v: any, target: Shape): (number?, any, any)
	local from, to = cast.cf.Position, target.cf.Position
	if cast.kind == "ball" and target.kind == "ball" then
		local r = cast.radius :: number + target.radius :: number
		local offset = from - to
		local a, b, c = v:Dot(v), offset:Dot(v), offset:Dot(offset) - r * r
		local discriminant = b * b - a * c
		if c < 0 or b >= 0 or discriminant < 0 then
			return nil, nil, nil
		end
		local t = (-b - math.sqrt(discriminant)) / a
		local normal = (offset + v * t).Unit
		return t, normal, to + normal * target.radius
	elseif cast.radius == 0 and target.kind == "cylinder" then
		local t, normal = rayCylinder(from, v, target)
		return t, normal, if t then from + v * t else nil
	elseif cast.kind == "ball" and cast.radius :: number > 0 then
		local t = advance(from, v, cast.radius :: number, target)
		if t == nil then
			return nil, nil, nil
		end
		local at = closestOn(from + v * t, target)
		return t, (from + v * t - at).Unit, at
	elseif target.kind == "ball" then
		-- A box onto a ball: the ball moves the other way against the box where it starts.
		local radius = target.radius :: number
		local t = advance(to, -v, radius, cast)
		if t == nil then
			return nil, nil, nil
		end
		local normal = (closestOn(to - v * t, cast) + v * t - to).Unit
		return t, normal, to + normal * radius
	end
	local t, normal = sweepPolys(polyOf(cast), v, polyOf(target))
	if t == nil then
		return nil, nil, nil
	end
	return t, normal, if cast.radius == 0 then from + v * t else closestOn(from + v * t, target)
end

local function overlaps(a: Shape, b: Shape): boolean
	if a.kind == "ball" and b.kind == "ball" then
		return (a.cf.Position - b.cf.Position).Magnitude <= a.radius :: number + b.radius :: number
	elseif a.kind == "ball" or b.kind == "ball" then
		local ball, other = if a.kind == "ball" then a else b, if a.kind == "ball" then b else a
		local center = ball.cf.Position
		return (center - closestOn(center, other)).Magnitude <= ball.radius :: number
	end
	return sweepPolys(polyOf(a), Vector3.zero, polyOf(b)) ~= nil
end

local function overlapsAny(a: { Shape }, b: { Shape }): boolean
	for _, x in a do
		for _, y in b do
			if overlaps(x, y) then
				return true
			end
		end
	end
	return false
end

-- The name of a part's shape: a Part's Shape, a wedge part's, else a box.
local function kindOf(part: any): string
	if part:IsA("Part") then
		return part.Shape.Name
	end
	return if part:IsA("WedgePart") then "Wedge" elseif part:IsA("CornerWedgePart") then "CornerWedge" else "Block"
end

-- The world box holding `shapes`: its low and high corners.
local function boxOf(shapes: { Shape }): (any, any)
	local low, high = Vector3.one * math.huge, -Vector3.one * math.huge
	for _, shape in shapes do
		local cf, half = shape.cf, shape.half
		local extent =
			Vector3.new(reach(cf, half, Vector3.xAxis), reach(cf, half, Vector3.yAxis), reach(cf, half, Vector3.zAxis))
		low, high = low:Min(cf.Position - extent), high:Max(cf.Position + extent)
	end
	return low, high
end

-- A part's world bounding box, by its Size (a ball's, by its sphere).
local function boundsOf(part: any): Shape
	local cf, size = part.CFrame, part.Size
	local half = if kindOf(part) == "Ball" then Vector3.one * math.min(size.X, size.Y, size.Z) / 2 else size / 2
	local reaches =
		Vector3.new(reach(cf, half, Vector3.xAxis), reach(cf, half, Vector3.yAxis), reach(cf, half, Vector3.zAxis))
	return solid("Block", CFrame.new(cf.Position), reaches * 2)
end

local WorldRoot = {}

-- false sends every part to the exact tests, for a spec to compare the broad phase with.
WorldRoot.broadPhase = true

function WorldRoot.install(engine: Engine.Engine)
	local membrane = engine.membrane
	local Include = roblox.Enum.RaycastFilterType.Include
	local RAY, OVERLAP = datatypes.globals.RaycastParams.new(), datatypes.globals.OverlapParams.new()
	local voxels = Terrain(engine)

	-- Collision groups by name, each with its id, and the pairs set not to collide.
	local ids: { [string]: number } = { Default = 0 }
	local apart: { [string]: { [string]: true? } } = {}
	local function collides(a: string, b: string): boolean
		return not (apart[a] and apart[a][b])
	end
	local function registered(name: string)
		if ids[name] == nil then
			error(`Collision group "{name}" is not registered`, 3)
		end
	end

	-- Collision geometry a spec gave a part (stage:collision), by part: pieces in its space.
	local geometry: { [any]: { { CFrame: any, Size: any, Shape: string } } } = setmetatable({}, { __mode = "k" }) :: any

	-- A part's solids: the pieces a spec gave it (unless its CollisionFidelity is Box), else its
	-- own shape.
	local function shapesOf(part: any): { Shape }
		local pieces = geometry[part]
		local ok, fidelity = pcall(function()
			return part.CollisionFidelity
		end)
		if pieces and not (ok and fidelity.Name == "Box") then
			local out = {}
			for _, piece in pieces do
				table.insert(out, solid(piece.Shape, part.CFrame * piece.CFrame, piece.Size))
			end
			return out
		end
		return { solid(kindOf(part), part.CFrame, part.Size) }
	end

	-- Whether `part` can meet the box from `low` to `high`: its own box (holding any of its shapes)
	-- is not apart from it. A part with pieces (stage:collision) always can.
	local function near(part: any, low: any, high: any): boolean
		if geometry[part] or not WorldRoot.broadPhase then
			return true
		end
		local cf = part.CFrame
		local partLow, partHigh = boxOf({ { kind = "poly", cf = cf, half = part.Size / 2 } })
		return partLow.X <= high.X + PAD
			and partHigh.X >= low.X - PAD
			and partLow.Y <= high.Y + PAD
			and partHigh.Y >= low.Y - PAD
			and partLow.Z <= high.Z + PAD
			and partHigh.Z >= low.Z - PAD
	end

	-- The parts under `root` that the params let a query see, and whether they let it see the
	-- terrain.
	local function candidates(root: any, params: any): ({ any }, boolean)
		local filter = {}
		for _, instance in params.FilterDescendantsInstances do
			table.insert(filter, membrane.real(instance))
		end
		local include = datatypes.real(params.FilterType) == Include
		local found, terrain = {}, false
		for _, part in root:GetDescendants() do
			if
				part:IsA("BasePart")
				and (part.CanCollide or part.CanQuery)
				and (part.CanCollide or not params.RespectCanCollide)
				and collides(part.CollisionGroup, params.CollisionGroup)
			then
				local listed = false
				for _, instance in filter do
					listed = listed or part == instance or part:IsDescendantOf(instance)
				end
				if listed ~= include then
					continue
				elseif part:IsA("Terrain") then
					terrain = true
				else
					table.insert(found, part)
				end
			end
		end
		return found, terrain
	end

	local function cast(root: any, shape: Shape, v: any, params: any?): any
		params = params or RAY
		local best, hit, normal, position, material = math.huge, nil, nil, nil, nil
		local parts, terrain = candidates(membrane.real(root), params)
		local low, high = boxOf({ shape })
		low, high = low:Min(low + v), high:Max(high + v)
		for _, part in parts do
			if not near(part, low, high) then
				continue
			end
			local pieces = shapesOf(part)
			-- A shape cast starting inside one piece starts inside the part.
			if shape.radius ~= 0 and #pieces > 1 and overlapsAny({ shape }, pieces) then
				pieces = {}
			end
			for _, piece in pieces do
				local t, n, at = sweep(shape, v, piece)
				if t and t >= 0 and t <= 1 and t < best then
					best, hit, normal, position, material = t, part, n, at, part.Material
				end
			end
		end
		if terrain then
			local from, to = shape.cf.Position, shape.cf.Position + v
			local extent = Vector3.new(
				reach(shape.cf, shape.half, Vector3.xAxis),
				reach(shape.cf, shape.half, Vector3.yAxis),
				reach(shape.cf, shape.half, Vector3.zAxis)
			)
			local ignoreWater = params.IgnoreWater
			for _, cell in voxels.solids(from:Min(to) - extent, from:Max(to) + extent, ignoreWater) do
				local t, n, at = sweep(shape, v, solid("Block", cell.cf, cell.size))
				if
					t
					and t >= 0
					and t <= 1
					and t < best
					and voxels.surface(at, n, cell.material.Name == "Water", ignoreWater)
				then
					best, hit, normal, position, material = t, voxels.terrain, n, at, cell.material
				end
			end
		end
		if hit == nil then
			return nil
		end
		return table.freeze(setmetatable({
			Instance = membrane.wrap(hit),
			Position = position,
			Normal = normal,
			Distance = best * v.Magnitude,
			Material = datatypes.standIn(material),
		}, RESULT))
	end

	local function overlap(root: any, shapes: { Shape }, params: any?, bounds: boolean, except: any?): { any }
		params = params or OVERLAP
		local found = {}
		local low, high = boxOf(shapes)
		for _, part in (candidates(membrane.real(root), params)) do
			if
				part ~= except
				and near(part, low, high)
				and overlapsAny(shapes, if bounds then { boundsOf(part) } else shapesOf(part))
			then
				table.insert(found, part)
				if #found == params.MaxParts then
					break
				end
			end
		end
		return membrane.wrap(found)
	end

	local groups = {
		RegisterCollisionGroup = function(_, name: string)
			if ids[name] then
				return
			end
			local used = {}
			for _, id in ids do
				used[id] = true
			end
			for id = 1, MAX_GROUPS - 1 do
				if not used[id] then
					ids[name] = id
					return
				end
			end
			error(`Could not register collision group "{name}": {MAX_GROUPS} groups are registered`, 2)
		end,
		UnregisterCollisionGroup = function(_, name: string)
			assert(name ~= "Default", "The Default collision group cannot be unregistered")
			ids[name] = nil
			apart[name] = nil
			for _, others in apart do
				others[name] = nil
			end
		end,
		IsCollisionGroupRegistered = function(_, name: string): boolean
			return ids[name] ~= nil
		end,
		GetMaxCollisionGroups = function(): number
			return MAX_GROUPS
		end,
		GetRegisteredCollisionGroups = function(): { any }
			local list = {}
			for name, id in ids do
				local mask = 0
				for other, otherId in ids do
					if collides(name, other) then
						mask = bit32.bor(mask, bit32.lshift(1, otherId))
					end
				end
				table.insert(list, { id = id, mask = mask, name = name })
			end
			table.sort(list, function(a, b)
				return a.id < b.id
			end)
			return list
		end,
		CollisionGroupSetCollidable = function(_, a: string, b: string, collidable: boolean)
			registered(a)
			registered(b)
			for _, ends in { { a, b }, { b, a } } do
				apart[ends[1]] = apart[ends[1]] or {}
				apart[ends[1]][ends[2]] = if collidable then nil else true
			end
		end,
		CollisionGroupsAreCollidable = function(_, a: string, b: string): boolean
			registered(a)
			registered(b)
			return collides(a, b)
		end,
	}
	engine.builtin("PhysicsService", groups)
	engine.builtin("WorldRoot", groups)
	engine.builtin("WorldRoot", {
		Raycast = function(root: any, origin: any, direction: any, params: any?): any
			local ray = { kind = "ball", cf = CFrame.new(origin), half = Vector3.zero, radius = 0 }
			return cast(root, ray, direction, params)
		end,
		Blockcast = function(root: any, cframe: any, size: any, direction: any, params: any?): any
			return cast(root, solid("Block", cframe, size), direction, params)
		end,
		Spherecast = function(root: any, position: any, radius: number, direction: any, params: any?): any
			return cast(root, solid("Ball", CFrame.new(position), Vector3.one * radius * 2), direction, params)
		end,
		GetPartBoundsInBox = function(root: any, cframe: any, size: any, params: any?): { any }
			return overlap(root, { solid("Block", cframe, size) }, params, true)
		end,
		GetPartBoundsInRadius = function(root: any, position: any, radius: number, params: any?): { any }
			return overlap(root, { solid("Ball", CFrame.new(position), Vector3.one * radius * 2) }, params, true)
		end,
		GetPartsInPart = function(root: any, part: any, params: any?): { any }
			local real = membrane.real(part)
			return overlap(root, shapesOf(real), params, false, real)
		end,
	})

	-- The parts `part` touches, as physics counts contact: parts in Workspace its shape overlaps,
	-- CanTouch on both and not both Anchored, in tree order.
	local function touching(part: any): { any }
		local workspace = engine.game:GetService("Workspace")
		local found = {}
		if not (part.CanTouch and part:IsDescendantOf(workspace)) then
			return found
		end
		local shapes = shapesOf(part)
		local low, high = boxOf(shapes)
		for _, other in workspace:GetDescendants() do
			if
				other ~= part
				and other:IsA("BasePart")
				and not other:IsA("Terrain")
				and other.CanTouch
				and not (part.Anchored and other.Anchored)
				and near(other, low, high)
				and overlapsAny(shapes, shapesOf(other))
			then
				table.insert(found, other)
			end
		end
		return found
	end
	local function fireTouches(part: any, now: { any }, other: { any }, event: string)
		for _, item in now do
			if not table.find(other, item) then
				membrane.fire(part, event, item)
				membrane.fire(item, event, part)
			end
		end
	end

	return {
		-- stage:collision: the pieces of `part`'s collision geometry, or nil for its own shape.
		collision = function(part: any, pieces: { { CFrame: any?, Size: any, Shape: any? } }?)
			assert(part:IsA("BasePart"), `stage:collision shapes a BasePart, not a {part.ClassName}`)
			local made = nil
			local given: { any } = pieces or {}
			for index, piece in given do
				assert(typeof(piece.Size) == "Vector3", `stage:collision: piece {index} has no Size`)
				made = made or {}
				table.insert(made, {
					CFrame = piece.CFrame or CFrame.identity,
					Size = piece.Size,
					Shape = if piece.Shape then datatypes.real(piece.Shape).Name else "Block",
				})
			end
			geometry[part] = made
		end,
		-- stage:physics: `part` moved as physics moves it, firing no change events, then Touched
		-- and TouchEnded (on both parts) for what it starts and stops touching.
		physics = function(part: any, values: { [string]: any })
			assert(part:IsA("BasePart"), `stage:physics moves a BasePart, not a {part.ClassName}`)
			for key in values do
				assert(PHYSICAL[key], `stage:physics: physics does not move {key}; it moves {PHYSICAL_LIST}`)
			end
			local before = touching(part)
			for key, value in values do
				membrane.write(part, key, value, true, true)
			end
			local after = touching(part)
			fireTouches(part, after, before, "Touched")
			fireTouches(part, before, after, "TouchEnded")
		end,
	}
end

return WorldRoot
