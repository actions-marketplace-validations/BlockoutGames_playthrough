--!strict
-- TextBox focus in a stage, one TextBox at a time, as a client has. Keeps: CaptureFocus (the
-- focused one loses focus first), ReleaseFocus(submitted), IsFocused, the Focused and
-- FocusLost(enterPressed, inputThatCausedFocusLoss) events, and UserInputService's
-- GetFocusedTextBox, TextBoxFocused and TextBoxFocusReleased. Focus a script releases has no input
-- that caused it (nil).
-- shortcut: no typing, clicks or keys move focus (a spec calls these methods); a focused TextBox
-- that leaves the game keeps focus until released. Add input when a spec needs to press Enter.

local Engine = require("../engine")

return function(engine: Engine.Engine)
	local membrane = engine.membrane
	local input = engine.game:GetService("UserInputService")
	local focused: any = nil -- the Lune TextBox

	local function release(submitted: boolean)
		local box = focused
		if box then
			focused = nil
			membrane.fire(box, "FocusLost", submitted, nil)
			membrane.fire(input, "TextBoxFocusReleased", box)
		end
	end

	engine.builtin("TextBox", {
		CaptureFocus = function(self: any)
			local box = membrane.real(self)
			if focused ~= box then
				release(false)
				focused = box
				membrane.fire(box, "Focused")
				membrane.fire(input, "TextBoxFocused", box)
			end
		end,
		ReleaseFocus = function(self: any, submitted: boolean?)
			if focused == membrane.real(self) then
				release(submitted == true)
			end
		end,
		IsFocused = function(self: any): boolean
			return focused == membrane.real(self)
		end,
	})
	engine.builtin("UserInputService", {
		GetFocusedTextBox = function(): any
			return membrane.wrap(focused)
		end,
	})
	return nil
end
