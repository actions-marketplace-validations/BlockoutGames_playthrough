--!strict
-- TweenService in a stage (TweenInfo is in datatypes.luau). Keeps: Create (a Tween instance
-- for an instance and its goals, each goal checked to be a property); Play: each frame of
-- stage:advance sets the properties between where they were at Play and the goals, eased by the
-- info's EasingStyle and EasingDirection as GetValue gives it, after DelayTime, back again when it
-- Reverses, RepeatCount more times (-1: for ever), each repeat after its own delay; then the
-- properties are at their end (the goals, or where they started when it Reverses), PlaybackState
-- is Completed and Completed fires. Numbers, Vector2, Vector3, CFrame, Color3, UDim and UDim2 move
-- on the way; any other value (a boolean, an EnumItem) is set at the end. Pause (Play resumes
-- where it paused), Cancel (Completed fires with Cancelled; Play starts over), GetValue. Does not
-- claim GetValueFromTweenInfo, SmoothDamp, or which of two tweens of one property wins.

local roblox: any = require("@lune/roblox")
local Engine = require("../engine")
local datatypes = require("../datatypes")

type State = {
	instance: any,
	info: any,
	goals: { [string]: any },
	starts: { [string]: any },
	elapsed: number, -- seconds played before `started`
	started: number,
	playing: boolean,
	timer: thread?,
}

-- Each EasingStyle's In curve over 0..1; Out and InOut are built from it, as Roblox's are.
local IN: { [string]: (number) -> number } = {
	Linear = function(t)
		return t
	end,
	Sine = function(t)
		return 1 - math.cos(t * math.pi / 2)
	end,
	Quad = function(t)
		return t ^ 2
	end,
	Cubic = function(t)
		return t ^ 3
	end,
	Quart = function(t)
		return t ^ 4
	end,
	Quint = function(t)
		return t ^ 5
	end,
	Exponential = function(t)
		return if t == 0 then 0 else 2 ^ (10 * t - 10)
	end,
	Circular = function(t)
		return 1 - math.sqrt(1 - t * t)
	end,
	Back = function(t)
		return t * t * (2.70158 * t - 1.70158) -- InOut too: Roblox leaves out Penner's 1.525
	end,
	Bounce = function(t)
		local u = 1 - t -- Bounce's Out curve, at 1 - t
		local out
		if u < 1 / 2.75 then
			out = 7.5625 * u * u
		elseif u < 2 / 2.75 then
			u -= 1.5 / 2.75
			out = 7.5625 * u * u + 0.75
		elseif u < 2.5 / 2.75 then
			u -= 2.25 / 2.75
			out = 7.5625 * u * u + 0.9375
		else
			u -= 2.625 / 2.75
			out = 7.5625 * u * u + 0.984375
		end
		return 1 - out
	end,
	Elastic = function(t)
		-- Roblox's, measured in Studio: Out(u) = 1 + 2^(-10u) sin((u - p/4) 2pi/p) with p = 4/13, mirrored.
		local period = 4 / 13
		return if t == 0 or t == 1
			then t
			else -2 ^ (10 * t - 10) * math.sin((1 - t - period / 4) * 2 * math.pi / period)
	end,
}

-- TweenService:GetValue: how far along a tween is at `alpha` (0..1) of its time.
local function ease(alpha: number, style: any, direction: any): number
	local curve = IN[style.Name]
	alpha = math.clamp(alpha, 0, 1)
	if direction.Name == "In" then
		return curve(alpha)
	elseif direction.Name == "Out" then
		return 1 - curve(1 - alpha)
	end
	return if alpha < 0.5 then curve(2 * alpha) / 2 else 1 - curve(2 - 2 * alpha) / 2
end

-- How long a tween plays, delays and repeats included (math.huge for ever).
local function length(info: any): number
	local cycle = info.DelayTime + info.Time * (if info.Reverses then 2 else 1)
	return if info.RepeatCount < 0 then math.huge else cycle * (info.RepeatCount + 1)
end

-- Where a tween is `t` seconds after Play, from 0 (its start) to 1 (its goals), or nil while it
-- waits out a delay.
local function positionAt(info: any, t: number): number?
	if info.Time <= 0 then
		return nil
	end
	local cycle = info.DelayTime + info.Time * (if info.Reverses then 2 else 1)
	local repeats = math.floor(t / cycle)
	if info.RepeatCount >= 0 then
		repeats = math.min(repeats, info.RepeatCount)
	end
	local run = t - repeats * cycle - info.DelayTime
	if run < 0 then
		return nil
	end
	local position = math.min(run / info.Time, if info.Reverses then 2 else 1)
	return if position > 1 then 2 - position else position
end

local LERPS = { Vector2 = true, Vector3 = true, CFrame = true, Color3 = true, UDim2 = true }

-- The value `x` of the way from `a` to `b`, or nil for a type that does not move.
local function lerp(a: any, b: any, x: number): any
	local kind = typeof(a)
	if kind == "number" then
		return a + (b - a) * x
	elseif kind == "UDim" then
		return roblox.UDim.new(a.Scale + (b.Scale - a.Scale) * x, a.Offset + (b.Offset - a.Offset) * x)
	end
	return if LERPS[kind] then a:Lerp(b, x) else nil
end

return function(engine: Engine.Engine)
	local membrane = engine.membrane
	local scheduler = engine.scheduler
	local states: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any
	local playing: { [any]: State } = {} -- a playing tween is kept, as Roblox keeps it
	local PlaybackState = roblox.Enum.PlaybackState

	local function stateOf(tween: any): State
		return states[membrane.real(tween)]
	end

	local function stop(tween: any, state: State, playback: any)
		if state.timer then
			scheduler.task.cancel(state.timer)
			state.timer = nil
		end
		state.playing = false
		playing[tween] = nil
		membrane.write(tween, "PlaybackState", playback, true)
	end

	table.insert(engine.frames, function()
		for _, state in playing do
			local info = state.info
			local position = positionAt(info, state.elapsed + scheduler.now() - state.started)
			if position then
				local x = ease(position, info.EasingStyle, info.EasingDirection)
				for property, goal in state.goals do
					local value = lerp(state.starts[property], goal, x)
					if value ~= nil then
						membrane.write(state.instance, property, value, false)
					end
				end
			end
		end
	end)

	engine.builtin("TweenService", {
		Create = function(_, instance: any, info: any, goals: { [string]: any }): any
			assert(membrane.real(instance), "TweenService:Create: the first argument must be an Instance")
			assert(
				datatypes.typeof(info) == "TweenInfo",
				"TweenService:Create: the second argument must be a TweenInfo"
			)
			for property in goals do
				local _ = instance[property] -- errors for a member the instance does not have
			end
			local real = roblox.Instance.new("Tween")
			membrane.made(real)
			local tween = membrane.wrap(real)
			membrane.write(tween, "Instance", instance, true)
			membrane.write(tween, "PlaybackState", PlaybackState.Begin, true)
			states[membrane.real(tween)] = {
				instance = instance,
				info = info,
				goals = table.clone(goals),
				starts = {},
				elapsed = 0,
				started = 0,
				playing = false,
			}
			return tween
		end,
		GetValue = function(_, alpha: number, style: any, direction: any): number
			return ease(alpha, style, direction)
		end,
	})
	engine.builtin("Tween", {
		Play = function(tween: any)
			local state = stateOf(tween)
			if state.playing then
				return
			end
			if datatypes.real(tween.PlaybackState) ~= PlaybackState.Paused then
				state.elapsed = 0
				for property in state.goals do
					state.starts[property] = state.instance[property]
				end
			end
			state.started = scheduler.now()
			state.playing = true
			playing[tween] = state
			membrane.write(tween, "PlaybackState", PlaybackState.Playing, true)
			local left = length(state.info) - state.elapsed
			if left < math.huge then
				state.timer = scheduler.task.delay(left, function()
					state.timer = nil
					for property, goal in state.goals do
						local value = if state.info.Reverses then state.starts[property] else goal
						membrane.write(state.instance, property, value, false)
					end
					stop(tween, state, PlaybackState.Completed)
					membrane.fire(tween, "Completed", PlaybackState.Completed)
				end)
			end
		end,
		Pause = function(tween: any)
			local state = stateOf(tween)
			if state.playing then
				state.elapsed += scheduler.now() - state.started
				stop(tween, state, PlaybackState.Paused)
			end
		end,
		Cancel = function(tween: any)
			local state = stateOf(tween)
			local was = state.playing or datatypes.real(tween.PlaybackState) == PlaybackState.Paused
			stop(tween, state, PlaybackState.Cancelled)
			if was then
				membrane.fire(tween, "Completed", PlaybackState.Cancelled)
			end
		end,
	})
end
