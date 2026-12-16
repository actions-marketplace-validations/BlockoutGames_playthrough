--!strict
-- Getting a client's screen ready, in a client stage: Roblox's chat follows the ShowChat option,
-- and input waits for the window and the top bar.
local Playthrough = require("../../../packages/runtime/src")
local test, expect = Playthrough.test, Playthrough.expect

local SCREEN = "packages/runtime/src/Client/Screen.luau"

local function client(): (any, any)
	local stage = Playthrough.backstage({ side = "client" })
	return stage, stage:require(SCREEN)
end

-- Counts the stage's frames from now: the spec's clock is not the stage's.
local function frames(stage: any): () -> number
	local count = 0
	stage.game:GetService("RunService").Heartbeat:Connect(function()
		count += 1
	end)
	return function()
		return count
	end
end

return Playthrough.spec(function()
	test("Roblox's chat is hidden unless the server sets ShowChat, and follows it after", function()
		local stage, Screen = client()
		local chat = stage.game:GetService("TextChatService")
		local window = stage.Instance.new("ChatWindowConfiguration", chat)
		local bar = stage.Instance.new("ChatInputBarConfiguration", chat)
		local core = stage:stub("StarterGui", "SetCoreGuiEnabled")
		local folder = stage.Instance.new("Folder")

		Screen.followChatOption(folder)
		expect(window.Enabled).toBe(false)
		expect(bar.Enabled).toBe(false)
		expect(core).toHaveBeenLastCalledWith(expect.anything(), Enum.CoreGuiType.Chat, false)

		folder:SetAttribute("ShowChat", true)
		stage:advance(0)
		expect(window.Enabled).toBe(true)
		expect(bar.Enabled).toBe(true)
		expect(core).toHaveBeenLastCalledWith(expect.anything(), Enum.CoreGuiType.Chat, true)
	end)

	test("a game without TextChatService's windows still follows the option", function()
		local stage, Screen = client()
		local core = stage:stub("StarterGui", "SetCoreGuiEnabled")
		Screen.followChatOption(stage.Instance.new("Folder"))
		expect(core).toHaveBeenCalledTimes(1)
	end)

	test("with the window open and the top bar in place, input waits a few frames for layouts", function()
		local stage, Screen = client()
		stage:set(stage.game.Workspace.CurrentCamera, "ViewportSize", Vector2.new(1280, 720))
		stage:set(stage.game:GetService("GuiService"), "TopbarInset", Rect.new(0, 0, 1280, 58))
		local elapsed = frames(stage)
		Screen.waitForTopbar()
		expect(elapsed()).toBe(5)
	end)

	test("waits for the window to open, then for the top bar, then goes on without one", function()
		local stage, Screen = client()
		local camera = stage.game.Workspace.CurrentCamera
		stage:set(camera, "ViewportSize", Vector2.new(1, 1))
		stage:set(stage.game:GetService("GuiService"), "TopbarInset", Rect.new(0, 0, 0, 0))
		local elapsed = frames(stage)
		stage.game:GetService("RunService").Heartbeat:Connect(function()
			if elapsed() == 120 then
				stage:set(camera, "ViewportSize", Vector2.new(1280, 720))
			end
		end)
		Screen.waitForTopbar()
		-- 2 seconds for the window, 10 for a top bar that never comes, 5 frames to settle.
		expect(elapsed()).toBe(120 + 600 + 5)
	end)

	test("a window that never opens is waited for a minute", function()
		local stage, Screen = client()
		stage:set(stage.game.Workspace.CurrentCamera, "ViewportSize", Vector2.new(1, 1))
		stage:set(stage.game:GetService("GuiService"), "TopbarInset", Rect.new(0, 0, 1280, 58))
		local elapsed = frames(stage)
		Screen.waitForTopbar()
		expect(math.round(elapsed() / 60)).toBe(60)
	end)
end)
