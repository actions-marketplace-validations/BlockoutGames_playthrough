--!strict
-- What a game has, for `playthrough survey` and the specs it writes: on the server, the remotes,
-- prompts, click detectors, modules, tools and spawns the place holds once its scripts have run;
-- on a client, the ScreenGuis a player has on join with their buttons and text boxes. Pure,
-- given the instances: Lune specs build the tree. Paths are lists of names from the DataModel
-- down, since a name may hold dots (a Remo remote's "shop.buy").

local Survey = {}

-- The services a game's own content lives in; Roblox's (CoreGui, Chat...) are left out.
local SERVICES = {
	Workspace = true,
	ReplicatedStorage = true,
	ReplicatedFirst = true,
	ServerScriptService = true,
	ServerStorage = true,
	StarterGui = true,
	StarterPack = true,
	StarterPlayer = true,
	Lighting = true,
	SoundService = true,
	Teams = true,
}

-- Installed packages: their modules and remotes are not the game's (Remo's remotes are, see below).
local PACKAGE_FOLDERS = { Packages = true, DevPackages = true, ServerPackages = true, _Index = true }

-- ScreenGuis Roblox itself puts in a player's PlayerGui (Studio's free camera, touch controls).
local ROBLOX_GUIS = { Freecam = true, TouchGui = true }

local MAX_ITEMS = 200 -- per list; a huge place is cut short, with `truncated`

export type Path = { string }
export type World = {
	remotes: { { path: Path, class: string, remo: string? } },
	prompts: { { path: Path, action: string, object: string, hold: number, distance: number } },
	clickDetectors: { { path: Path, distance: number } },
	modules: { Path },
	tools: { Path },
	spawns: { Path },
	starterGuis: { string },
	truncated: boolean?,
}

export type Element = { name: string, path: string, text: string?, testId: string?, visible: boolean }
export type Gui = { name: string, enabled: boolean, buttons: { Element }, inputs: { Element } }

function Survey.path(instance: Instance): Path
	local names = {}
	local node: Instance? = instance
	while node and node.Parent and not node:IsA("DataModel") do
		table.insert(names, 1, node.Name)
		node = node.Parent
	end
	return names
end

-- Remo (littensy/remo) makes one remote per declared remote, named with its dotted name, in a
-- Configuration called "container".
local function remoName(remote: Instance): string?
	local parent = remote.Parent
	return if parent and parent:IsA("Configuration") and parent.Name == "container" then remote.Name else nil
end

local function inside(instance: Instance, list: { Instance }): boolean
	for _, other in list do
		if instance == other or instance:IsDescendantOf(other) then
			return true
		end
	end
	return false
end

local function inPackage(instance: Instance): boolean
	local node = instance.Parent
	while node and not node:IsA("DataModel") do
		if PACKAGE_FOLDERS[node.Name] then
			return true
		end
		node = node.Parent
	end
	return false
end

-- The game's content under `root` (the DataModel). `ignore` holds what is not the game's: the
-- players' characters and Playthrough's own folder.
function Survey.world(root: Instance, ignore: { Instance }?): World
	local skip = ignore or {}
	local world: World = {
		remotes = {},
		prompts = {},
		clickDetectors = {},
		modules = {},
		tools = {},
		spawns = {},
		starterGuis = {},
	}
	local function add(list: { any }, item: any)
		if #list < MAX_ITEMS then
			table.insert(list, item)
		else
			world.truncated = true
		end
	end
	for _, service in root:GetChildren() do
		if not SERVICES[service.ClassName] then
			continue
		end
		for _, instance in service:GetDescendants() do
			if inside(instance, skip) then
				continue
			end
			if
				instance:IsA("RemoteEvent")
				or instance:IsA("UnreliableRemoteEvent")
				or instance:IsA("RemoteFunction")
			then
				local remo = remoName(instance)
				if remo or not inPackage(instance) then
					add(world.remotes, { path = Survey.path(instance), class = instance.ClassName, remo = remo })
				end
			elseif instance:IsA("ProximityPrompt") then
				add(world.prompts, {
					path = Survey.path(instance),
					action = instance.ActionText,
					object = instance.ObjectText,
					hold = instance.HoldDuration,
					distance = instance.MaxActivationDistance,
				})
			elseif instance:IsA("ClickDetector") then
				add(world.clickDetectors, { path = Survey.path(instance), distance = instance.MaxActivationDistance })
			elseif instance:IsA("ModuleScript") then
				if not inPackage(instance) then
					add(world.modules, Survey.path(instance))
				end
			elseif instance:IsA("Tool") then
				add(world.tools, Survey.path(instance))
			elseif instance:IsA("SpawnLocation") then
				add(world.spawns, Survey.path(instance))
			elseif instance:IsA("ScreenGui") and instance.Parent == service then
				add(world.starterGuis, instance.Name)
			end
		end
	end
	return world
end

-- Whether an element shows: it and every GuiObject above it Visible, in an enabled ScreenGui.
-- Only called on what is inside a ScreenGui, so the walk always meets one.
local function shown(instance: Instance): boolean
	local node: Instance = instance
	while not node:IsA("LayerCollector") do
		if node:IsA("GuiObject") and not node.Visible then
			return false
		end
		node = node.Parent :: Instance
	end
	return (node :: LayerCollector).Enabled
end

local function element(instance: GuiObject, gui: Instance): Element
	local names = {}
	local node: Instance? = instance
	while node and node ~= gui do
		table.insert(names, 1, node.Name)
		node = node.Parent
	end
	local text = nil
	if instance:IsA("TextButton") or instance:IsA("TextLabel") then
		text = (instance :: TextButton).ContentText
	elseif instance:IsA("TextBox") then
		text = if instance.PlaceholderText ~= "" then instance.PlaceholderText else instance.Text
	end
	local testId = instance:GetAttribute("TestId")
	return {
		name = instance.Name,
		path = table.concat(names, " > "),
		text = if text and text ~= "" then text else nil,
		testId = if type(testId) == "string" then testId else nil,
		visible = shown(instance),
	}
end

-- The ScreenGuis in a player's PlayerGui (SurfaceGuis and BillboardGuis are in the world, not
-- on the screen), each with its buttons and text boxes.
function Survey.screen(playerGui: Instance): { Gui }
	local guis = {}
	for _, gui in playerGui:GetChildren() do
		if not gui:IsA("ScreenGui") or ROBLOX_GUIS[gui.Name] then
			continue
		end
		local entry: Gui = { name = gui.Name, enabled = gui.Enabled, buttons = {}, inputs = {} }
		for _, instance in gui:GetDescendants() do
			local list = if instance:IsA("GuiButton")
				then entry.buttons
				elseif instance:IsA("TextBox") then entry.inputs
				else nil
			if list and #list < MAX_ITEMS then
				table.insert(list, element(instance :: GuiObject, gui))
			end
		end
		table.insert(guis, entry)
	end
	table.sort(guis, function(a, b)
		return a.name < b.name
	end)
	return guis
end

-- Waits until the PlayerGui stops changing (the game's scripts have built their interface): its
-- descendant count the same for `quiet` seconds, at most `limit` seconds.
function Survey.settle(playerGui: Instance, quiet: number, limit: number)
	local deadline = os.clock() + limit
	local count, since = #playerGui:GetDescendants(), os.clock()
	while os.clock() < deadline and os.clock() - since < quiet do
		task.wait(0.1)
		local now = #playerGui:GetDescendants()
		if now ~= count then
			count, since = now, os.clock()
		end
	end
end

return Survey
