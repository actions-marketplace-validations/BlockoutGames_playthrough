--!strict
-- A Sound's playback state, with no audio. Keeps: Play and Resume (Playing and IsPlaying true,
-- IsPaused false), Pause and Stop (the reverse; Stop also puts TimePosition back to 0), each
-- firing its event (Played, Resumed, Paused, Stopped) with the SoundId, as Roblox does; IsPlaying
-- false, IsPaused true, TimeLength and PlaybackLoudness 0 until then.
-- Does not claim loading or time: TimePosition never moves, Ended and Loaded never fire, and
-- TimeLength stays 0 (stage:set it, or fire Ended).

local Engine = require("../engine")

return function(engine: Engine.Engine)
	local membrane = engine.membrane
	membrane.classValues.Sound = { IsPlaying = false, IsPaused = true, TimeLength = 0, PlaybackLoudness = 0 }

	local function playing(sound: any, on: boolean, event: string)
		local real = membrane.real(sound)
		membrane.write(real, "Playing", on, true)
		membrane.write(real, "IsPlaying", on, true)
		membrane.write(real, "IsPaused", not on, true)
		if event == "Stopped" then
			membrane.write(real, "TimePosition", 0, true)
		end
		membrane.fire(real, event, sound.SoundId)
	end

	engine.builtin("Sound", {
		Play = function(sound: any)
			playing(sound, true, "Played")
		end,
		Resume = function(sound: any)
			playing(sound, true, "Resumed")
		end,
		Pause = function(sound: any)
			playing(sound, false, "Paused")
		end,
		Stop = function(sound: any)
			playing(sound, false, "Stopped")
		end,
	})
	return nil
end
