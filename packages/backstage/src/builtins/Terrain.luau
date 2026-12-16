--!strict
-- Workspace.Terrain in a stage: Roblox's grid of 4-stud cells, each a material and an occupancy
-- (0 to 1; Air is empty). Keeps FillBlock, FillBall, FillRegion, ReadVoxels and WriteVoxels
-- (regions on the grid and resolution 4, as Roblox requires; ReadVoxels' arrays indexed
-- [x][y][z], each with its Size), and the cells WorldRoot's casts hit: Instance the Terrain,
-- Material the cell's, water skipped with IgnoreWater, a cast starting inside terrain passing
-- through it (only a face between terrain and the outside, or between water and the rest, is hit).
-- Approximate: a fill's occupancy is the share of the cell inside the shape (sampled 4 times along
-- each side), a filled cell takes the new material when the shape fills at least as much of it as
-- it held, and Air empties what the shape covers. A cast meets a cell as a box from the cell's
-- floor up to its occupancy, so the tops of fills are where Roblox's smooth surface is, and a
-- partly filled cell's sides are on the grid. Does not claim the other fills (FillCylinder,
-- FillWedge), Clear, terrain in overlap queries, or touches with terrain.

local roblox: any = require("@lune/roblox")
local Engine = require("../engine")

local CELL = 4
local SAMPLES = 4
local SPAN, OFFSET = 2 ^ 16, 2 ^ 15
local Vector3, CFrame = roblox.Vector3, roblox.CFrame
local AIR = roblox.Enum.Material.Air

type Cell = { x: number, y: number, z: number, material: any, occupancy: number }

-- A cell a cast can hit: the box it fills.
export type Solid = { cf: any, size: any, material: any }

export type Voxels = {
	terrain: any,
	-- The cells with terrain that a box from `low` to `high` reaches.
	solids: (low: any, high: any, ignoreWater: boolean) -> { Solid },
	-- Whether a cell's face at `point` facing `normal` is terrain's surface: no cell the cast sees
	-- of the same kind (water, or not) is on its other side.
	surface: (point: any, normal: any, water: boolean, ignoreWater: boolean) -> boolean,
}

local function key(x: number, y: number, z: number): number
	return ((x + OFFSET) * SPAN + y + OFFSET) * SPAN + z + OFFSET
end

local function isWater(material: any): boolean
	return material.Name == "Water"
end

return function(engine: Engine.Engine): Voxels
	local workspace = engine.game:GetService("Workspace")
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if terrain == nil then
		terrain = roblox.Instance.new("Terrain")
		terrain.Name = "Terrain"
		terrain.Parent = workspace
	end
	local cells: { [number]: Cell } = {}
	local count = 0
	-- The cells ever filled lie between these (in cells).
	local low, high = Vector3.one * math.huge, -Vector3.one * math.huge

	-- What casts see: the cells as the last frame left them. Roblox's physics takes in a terrain edit
	-- at its next step (Studio: a ray just after FillBlock still finds what was there), while
	-- ReadVoxels sees it at once.
	local seen: { [number]: Cell } = {}
	local seenCount, dirty = 0, false
	table.insert(engine.frames, function()
		if dirty then
			seen, seenCount, dirty = table.clone(cells), count, false
		end
	end)

	local function get(x: number, y: number, z: number): Cell?
		return cells[key(x, y, z)]
	end

	local function put(x: number, y: number, z: number, material: any, occupancy: number)
		local at = key(x, y, z)
		dirty = true
		count -= if cells[at] then 1 else 0
		cells[at] = nil
		if material.Name ~= "Air" and occupancy > 0 then
			cells[at] = { x = x, y = y, z = z, material = material, occupancy = math.min(occupancy, 1) }
			count += 1
			low, high = low:Min(Vector3.new(x, y, z)), high:Max(Vector3.new(x, y, z))
		end
	end

	-- A region's first cell and its cells along each side, refusing one off the grid.
	local function grid(region: any, resolution: number, call: string): (any, any)
		if resolution ~= CELL then
			error(`{call}: resolution has to be 4`, 3)
		end
		local first = (region.CFrame.Position - region.Size / 2) / CELL
		local size = region.Size / CELL
		for _, value in { first.X, first.Y, first.Z, size.X, size.Y, size.Z } do
			if math.abs(value - math.round(value)) > 1e-6 then
				error(`{call}: region has to be aligned to the grid (use Region3:ExpandToGrid)`, 3)
			end
		end
		local function rounded(v: any): any
			return Vector3.new(math.round(v.X), math.round(v.Y), math.round(v.Z))
		end
		return rounded(first), rounded(size)
	end

	-- Fills the cells between world points `from` and `to` with `material` where `inside` says the
	-- shape is.
	local function fill(from: any, to: any, material: any, inside: (point: any) -> boolean)
		local step = CELL / SAMPLES
		for x = math.floor(from.X / CELL), math.ceil(to.X / CELL) - 1 do
			for y = math.floor(from.Y / CELL), math.ceil(to.Y / CELL) - 1 do
				for z = math.floor(from.Z / CELL), math.ceil(to.Z / CELL) - 1 do
					local hits = 0
					for a = 0.5, SAMPLES do
						for b = 0.5, SAMPLES do
							for c = 0.5, SAMPLES do
								local point = Vector3.new(x * CELL + a * step, y * CELL + b * step, z * CELL + c * step)
								hits += if inside(point) then 1 else 0
							end
						end
					end
					local share = hits / SAMPLES ^ 3
					local cell = get(x, y, z)
					if share == 0 then
						continue
					elseif material.Name == "Air" then
						if cell then
							put(x, y, z, cell.material, math.min(cell.occupancy, 1 - share))
						end
					elseif cell == nil or cell.material.Name == material.Name or share >= cell.occupancy then
						put(x, y, z, material, math.max(share, if cell then cell.occupancy else 0))
					end
				end
			end
		end
	end

	engine.builtin("Terrain", {
		FillBlock = function(_: any, cframe: any, size: any, material: any)
			local half = size / 2
			local reach = Vector3.zero
			for _, corner in
				{ Vector3.new(1, 1, 1), Vector3.new(-1, 1, 1), Vector3.new(1, -1, 1), Vector3.new(1, 1, -1) }
			do
				local offset = cframe:VectorToWorldSpace(corner * half)
				reach = reach:Max(Vector3.new(math.abs(offset.X), math.abs(offset.Y), math.abs(offset.Z)))
			end
			fill(cframe.Position - reach, cframe.Position + reach, material, function(point: any): boolean
				local l = cframe:PointToObjectSpace(point)
				return math.abs(l.X) <= half.X and math.abs(l.Y) <= half.Y and math.abs(l.Z) <= half.Z
			end)
		end,
		FillBall = function(_: any, center: any, radius: number, material: any)
			fill(center - Vector3.one * radius, center + Vector3.one * radius, material, function(point: any): boolean
				return (point - center).Magnitude <= radius
			end)
		end,
		FillRegion = function(_: any, region: any, resolution: number, material: any)
			local first, size = grid(region, resolution, "FillRegion")
			for x = first.X, first.X + size.X - 1 do
				for y = first.Y, first.Y + size.Y - 1 do
					for z = first.Z, first.Z + size.Z - 1 do
						put(x, y, z, material, 1)
					end
				end
			end
		end,
		ReadVoxels = function(_: any, region: any, resolution: number): (any, any)
			local first, size = grid(region, resolution, "ReadVoxels")
			local materials: any, occupancies: any = { Size = size }, { Size = size }
			for i = 1, size.X do
				materials[i], occupancies[i] = {}, {}
				for j = 1, size.Y do
					materials[i][j], occupancies[i][j] = {}, {}
					for k = 1, size.Z do
						local cell = get(first.X + i - 1, first.Y + j - 1, first.Z + k - 1)
						materials[i][j][k] = if cell then cell.material else AIR
						occupancies[i][j][k] = if cell then cell.occupancy else 0
					end
				end
			end
			return materials, occupancies
		end,
		WriteVoxels = function(_: any, region: any, resolution: number, materials: any, occupancies: any)
			local first, size = grid(region, resolution, "WriteVoxels")
			for i = 1, size.X do
				for j = 1, size.Y do
					for k = 1, size.Z do
						local material = materials[i] and materials[i][j] and materials[i][j][k]
						local occupancy = occupancies[i] and occupancies[i][j] and occupancies[i][j][k]
						if material == nil or occupancy == nil then
							error("WriteVoxels: the materials and occupancies have to be as big as the region", 2)
						end
						put(first.X + i - 1, first.Y + j - 1, first.Z + k - 1, material, occupancy)
					end
				end
			end
		end,
	})

	local function solid(cell: Cell): Solid
		local height = CELL * cell.occupancy
		return {
			cf = CFrame.new((cell.x + 0.5) * CELL, cell.y * CELL + height / 2, (cell.z + 0.5) * CELL),
			size = Vector3.new(CELL, height, CELL),
			material = cell.material,
		}
	end

	return {
		terrain = terrain,
		solids = function(from: any, to: any, ignoreWater: boolean): { Solid }
			local out = {}
			local first = Vector3.new(math.floor(from.X / CELL), math.floor(from.Y / CELL), math.floor(from.Z / CELL))
			local last = Vector3.new(math.floor(to.X / CELL), math.floor(to.Y / CELL), math.floor(to.Z / CELL))
			first, last = first:Max(low), last:Min(high)
			local span = last - first + Vector3.one
			local function add(cell: Cell?)
				if cell and not (ignoreWater and isWater(cell.material)) then
					table.insert(out, solid(cell))
				end
			end
			if span.X <= 0 or span.Y <= 0 or span.Z <= 0 then
				return out
			elseif span.X * span.Y * span.Z > seenCount then
				-- Fewer cells hold terrain than the box reaches: look at those.
				for _, cell in seen do
					local at = Vector3.new(cell.x, cell.y, cell.z)
					add(if at == at:Max(first):Min(last) then cell else nil)
				end
				return out
			end
			for x = first.X, last.X do
				for y = first.Y, last.Y do
					for z = first.Z, last.Z do
						add(seen[key(x, y, z)])
					end
				end
			end
			return out
		end,
		surface = function(point: any, normal: any, water: boolean, ignoreWater: boolean): boolean
			local beyond = point + normal * 0.01
			local cell =
				seen[key(math.floor(beyond.X / CELL), math.floor(beyond.Y / CELL), math.floor(beyond.Z / CELL))]
			return cell == nil
				or (ignoreWater and isWater(cell.material))
				or isWater(cell.material) ~= water
				or beyond.Y - cell.y * CELL > CELL * cell.occupancy
		end,
	}
end
