--!strict
-- A Playthrough session inside stages, for the runtime's server and client specs: a server stage
-- with the server harness's Session on its channel, and client stages running the client harness,
-- joined over that channel as in a Studio test. What only Studio has is stubbed here: the top bar
-- and the window are in place, VirtualInput records what it is sent, and PlayerGui answers which
-- elements are under a point from the rects the spec gave them (topmost, last drawn, first).
local Playthrough = require("../../packages/runtime/src")

local session = {}

session.RUNTIME = "packages/runtime/src"
session.INSET = Vector2.new(0, 58)

export type Sent = { method: string, args: { any } }

-- ReplicatedStorage.Playthrough with its Root, in `stage`.
local function folderIn(stage: any): any
	local folder = stage.Instance.new("Folder")
	folder.Name = "Playthrough"
	stage.Instance.new("Folder", folder).Name = "Root"
	folder.Parent = stage.game:GetService("ReplicatedStorage")
	return folder
end

-- A server stage with ReplicatedStorage.Playthrough and its Root, as the runner builds the place.
function session.place(): (any, any)
	local stage = Playthrough.backstage()
	return stage, folderIn(stage)
end

-- A server stage and its session, before any client joins, logging as the server harness does.
-- Returns the stage, the session and the log's entries.
function session.server(specPath: { string }?): (any, any, { any })
	local stage, folder = session.place()
	local Session = stage:require(`{session.RUNTIME}/Server/Session.luau`)
	local logs = stage:require(`{session.RUNTIME}/Server/Logs.luau`).start()
	local channel = stage.Instance.new("RemoteEvent")
	channel.Name = "Channel"
	local made = Session.new(channel, specPath or { "Spec" }, logs.add, logs.entries)
	channel.Parent = folder
	return stage, made, logs.entries
end

-- Builds GUI in a client stage: `ui(class, properties, children)`. Engine-owned values
-- (AbsolutePosition, AbsoluteSize, TextBounds, TextFits) are set as the engine would, through
-- stage:set; every GuiObject gets a 200x50 rect at the origin, and text that fits, unless the spec
-- says otherwise.
function session.builder(stage: any): (className: string, properties: { [string]: any }?, children: { any }?) -> any
	return function(className: string, properties: { [string]: any }?, children: { any }?): any
		local instance = stage.Instance.new(className)
		if instance:IsA("GuiObject") then
			stage:set(instance, "AbsolutePosition", Vector2.zero)
			stage:set(instance, "AbsoluteSize", Vector2.new(200, 50))
			if instance:IsA("TextLabel") or instance:IsA("TextButton") or instance:IsA("TextBox") then
				stage:set(instance, "TextFits", true)
				stage:set(instance, "TextBounds", Vector2.new(100, 14))
			end
		elseif instance:IsA("ScreenGui") then
			stage:set(instance, "AbsolutePosition", Vector2.zero)
			stage:set(instance, "AbsoluteSize", Vector2.new(1280, 662))
		end
		for name, value in (properties or {}) :: { [string]: any } do
			stage:set(instance, name, value)
		end
		for _, child in (children or {}) :: { any } do
			child.Parent = instance
		end
		return instance
	end
end

-- What a click at a point reaches: the shown GuiObjects whose rect holds it, last drawn first.
local function objectsAt(gui: any, x: number, y: number): { any }
	local found = {}
	for _, item in gui:GetDescendants() do
		if item:IsA("GuiObject") then
			local shown = item.Visible
			local node = item.Parent
			while shown and node and node ~= gui do
				shown = if node:IsA("GuiObject")
					then node.Visible
					elseif node:IsA("LayerCollector") then node.Enabled
					else true
				node = node.Parent
			end
			local min, max = item.AbsolutePosition, item.AbsolutePosition + item.AbsoluteSize
			if shown and x >= min.X and y >= min.Y and x < max.X and y < max.Y then
				table.insert(found, 1, item)
			end
		end
	end
	return found
end

-- Puts Studio's part of a client in `stage`: the window, the top bar, VirtualInput and hit tests.
-- Returns what VirtualInput is sent.
local function prepare(stage: any): { Sent }
	stage:set(stage.game.Workspace.CurrentCamera, "ViewportSize", Vector2.new(1280, 720))
	stage:set(stage.game:GetService("GuiService"), "TopbarInset", Rect.new(0, 0, 1280, session.INSET.Y))
	stage:stub("GuiService", "GetGuiInset", function()
		return session.INSET, Vector2.zero
	end)
	stage:stub("PlayerGui", "GetGuiObjectsAtPosition", function(gui: any, x: number, y: number)
		return objectsAt(gui, x, y)
	end)
	local sent: { Sent } = {}
	local device = setmetatable({}, {
		__index = function(_, method: string)
			return function(_: any, ...: any)
				table.insert(sent, { method = method, args = { ... } })
			end
		end,
	})
	stage:stub("UserInputService", "CreateVirtualInput", function()
		return device
	end)
	return sent
end

-- A client stage on its own, ready for input, with a builder for its screen (session.builder).
function session.screen(): (any, (className: string, properties: { [string]: any }?, children: { any }?) -> any, { Sent })
	local stage = Playthrough.backstage({ side = "client" })
	return stage, session.builder(stage), prepare(stage)
end

-- A client stage joined to `server`, its harness started, after the window and the top bar are
-- in place. Its channel comes when the server's does, as replication would bring it. Returns the
-- stage, its ReplicatedStorage.Playthrough, and what its VirtualInput was sent, in order.
-- `before(stage, folder)` runs before the harness starts.
function session.client(server: any, before: ((stage: any, folder: any) -> ())?): (any, any, { Sent })
	local stage = Playthrough.backstage({ side = "client", server = server })
	local folder = folderIn(stage)
	local there = server.game:GetService("ReplicatedStorage"):WaitForChild("Playthrough")
	local function mirror(child: any)
		if child.Name == "Channel" and not folder:FindFirstChild("Channel") then
			stage.Instance.new("RemoteEvent", folder).Name = "Channel"
		end
	end
	there.ChildAdded:Connect(mirror)
	for _, child in there:GetChildren() do
		mirror(child)
	end
	local sent = prepare(stage)
	if before then
		before(stage, folder)
	end
	local Harness = stage:require(`{session.RUNTIME}/Client/Harness.luau`)
	stage.game:GetService("RunService").Heartbeat:Once(function()
		Harness.start(folder)
	end)
	return stage, folder, sent
end

return session
