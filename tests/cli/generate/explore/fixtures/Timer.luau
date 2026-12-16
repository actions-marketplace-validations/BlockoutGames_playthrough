--!strict
-- A module for the test generator's specs: a record one function makes and the others take.
local Timer = {}

export type State = { left: number, done: boolean }

function Timer.start(seconds: number): State
	return { left = seconds, done = false }
end

function Timer.tick(state: State, delta: number): boolean
	if state.done then
		return false
	end
	state.left -= delta
	if state.left <= 0 then
		state.done = true
		return true
	end
	return false
end

return Timer
