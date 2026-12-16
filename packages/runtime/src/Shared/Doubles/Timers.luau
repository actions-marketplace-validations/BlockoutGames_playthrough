--!strict
-- Fake timers: a clock a spec moves by hand, so code that waits (task.delay, task.wait,
-- task.defer) runs at once and in order, and os.clock and os.time read the fake time.
-- `Timers.task` and `Timers.os` stand in for the globals: each call goes to the real one until a
-- spec calls useFake. `playthrough test` gives them to every module it loads except the runtime's
-- own, so the runner's timeouts keep real time. Jest's jest.useFakeTimers and Playthrough.timers
-- drive them, and the clocks of the spec's stages with them (Timers.attach). Times are seconds,
-- as Roblox's are. Pure.

local Timers = {}

-- Timers run by one runAll before it gives up: a timer that schedules itself forever.
Timers.LIMIT = 100000

type Entry = {
	at: number,
	order: number,
	thread: thread,
	args: { n: number, [number]: any },
	since: number?, -- set for task.wait, which resumes with the time it waited
}

local realTask: any = task
local realOs: any = os

-- A stage's clock (Playthrough.backstage): fake timers move it as they move their own. `id` is the
-- clock itself, which stages on one cloud share. `owns` says whether a thread is the stage's, and
-- `task` is the stage's own: a task call in a stage thread goes there, real or fake timers alike.
export type Clock = {
	id: any,
	advance: (seconds: number) -> (),
	timers: () -> (number, number?, number?),
	owns: (thread: thread) -> boolean,
	task: any,
}

-- By the stage that owns each, both held weakly so a stage the spec lets go of is freed: a clock
-- reaches its stage's handlers, which may reach the stage, and a weak key alone would keep that.
-- The owner keeps its clock alive (Timers.attach).
local clocks: { [any]: Clock } = setmetatable({}, { __mode = "kv" }) :: any

local fake = false
local now = 0 -- the fake os.clock
local systemAt = 0 -- the fake os.time when the fake clock read `clockAt`
local clockAt = 0
local queue: { Entry } = {}
local order = 0

-- The task library of the stage `thread` belongs to, or nil: a wait in a stage thread waits on
-- the stage's clock (Lune's own would leave the stage), and counts in its stats.
local function stageTask(thread: thread): any
	for _, clock in clocks do
		if clock.owns(thread) then
			return clock.task
		end
	end
	return nil
end

local function schedule(seconds: number?, thread: thread, args: { n: number, [number]: any }, since: number?)
	order += 1
	table.insert(
		queue,
		{ at = now + math.max(seconds or 0, 0), order = order, thread = thread, args = args, since = since }
	)
end

local function threadOf(callback: any): thread
	return if type(callback) == "thread" then callback else coroutine.create(callback)
end

-- Takes the next entry due by `limit` out of the queue: the earliest, then the first scheduled.
-- `among`, when given, limits it to those entries.
local function take(limit: number, among: { [Entry]: boolean }?): Entry?
	local best: Entry?, bestIndex = nil, 0
	for index, entry in queue do
		if entry.at <= limit and (among == nil or among[entry]) then
			if best == nil or entry.at < best.at or (entry.at == best.at and entry.order < best.order) then
				best, bestIndex = entry, index
			end
		end
	end
	if best then
		table.remove(queue, bestIndex)
	end
	return best
end

local function fire(entry: Entry)
	now = math.max(now, entry.at)
	if coroutine.status(entry.thread) ~= "suspended" then
		return
	end
	local ok, problem
	if entry.since then
		ok, problem = coroutine.resume(entry.thread, now - entry.since)
	else
		ok, problem = coroutine.resume(entry.thread, table.unpack(entry.args, 1, entry.args.n))
	end
	if not ok then
		error(problem, 0)
	end
end

local function run(limit: number, among: { [Entry]: boolean }?)
	assert(fake, "fake timers are off: call useFake (jest.useFakeTimers) first")
	for _ = 1, Timers.LIMIT do
		local entry = take(limit, among)
		if not entry then
			return
		end
		fire(entry)
	end
	error(`ran {Timers.LIMIT} timers and more are due: does a timer schedule itself forever?`, 0)
end

-- Each clock once.
local function eachClock(): { Clock }
	local seen, list = {}, {}
	for _, clock in clocks do
		if not seen[clock.id] then
			seen[clock.id] = true
			table.insert(list, clock)
		end
	end
	return list
end

-- shortcut: a stage's timers run after the spec's own, not interleaved with them by due time;
-- interleave them if a spec ever needs the two orders mixed. runOnlyPending moves a stage to its
-- last pending timer, so what those timers schedule before then runs too.
local function runClock(clock: Clock, onlyPending: boolean)
	if onlyPending then
		local count, _, last = clock.timers()
		if count > 0 then
			clock.advance(last :: number)
		end
		return
	end
	for _ = 1, Timers.LIMIT do
		local count, first = clock.timers()
		if count == 0 then
			return
		end
		clock.advance(math.max(first :: number, 0))
	end
	error(`ran {Timers.LIMIT} timers and more are due: does a timer schedule itself forever?`, 0)
end

-- `owner` must hold `clock` itself: this table does not.
function Timers.attach(owner: any, clock: Clock)
	clocks[owner] = clock
end

function Timers.useFake()
	if fake then
		return
	end
	fake = true
	now = realOs.clock()
	clockAt = now
	systemAt = realOs.time()
end

-- Back to real time; timers still pending are dropped, and the stages made so far are let go
-- (the runner calls this after each test, so fake time moves the stages of its own test).
function Timers.useReal()
	fake = false
	table.clear(queue)
	table.clear(clocks)
end

function Timers.isFake(): boolean
	return fake
end

-- Moves the clock on, running each timer that falls due on the way, in order.
function Timers.advance(seconds: number)
	assert(type(seconds) == "number" and seconds >= 0, "advance(seconds): seconds must be 0 or more")
	local target = now + seconds
	run(target, nil)
	now = target
	for _, clock in eachClock() do
		clock.advance(seconds)
	end
end

-- Runs timers until none are left, those they schedule included.
function Timers.runAll()
	run(math.huge, nil)
	for _, clock in eachClock() do
		runClock(clock, false)
	end
end

-- Runs the timers pending now, not the ones they schedule.
function Timers.runOnlyPending()
	local among = {}
	for _, entry in queue do
		among[entry] = true
	end
	run(math.huge, among)
	for _, clock in eachClock() do
		runClock(clock, true)
	end
end

function Timers.pending(): number
	local count = #queue
	for _, clock in eachClock() do
		count += (clock.timers())
	end
	return count
end

-- What os.time returns from now on (it goes on counting with the fake clock).
function Timers.setSystemTime(seconds: number)
	systemAt = seconds
	clockAt = now
end

Timers.task = setmetatable({
	delay = function(seconds: number?, callback: any, ...: any): thread
		local stage = stageTask(coroutine.running())
		if stage then
			return stage.delay(seconds, callback, ...)
		elseif not fake then
			return realTask.delay(seconds, callback, ...)
		end
		local thread = threadOf(callback)
		schedule(seconds, thread, table.pack(...))
		return thread
	end,
	defer = function(callback: any, ...: any): thread
		local stage = stageTask(coroutine.running())
		if stage then
			return stage.defer(callback, ...)
		elseif not fake then
			return realTask.defer(callback, ...)
		end
		local thread = threadOf(callback)
		schedule(0, thread, table.pack(...))
		return thread
	end,
	wait = function(seconds: number?): number
		local stage = stageTask(coroutine.running())
		if stage then
			return stage.wait(seconds)
		elseif not fake then
			return realTask.wait(seconds)
		end
		schedule(seconds, coroutine.running(), { n = 0 }, now)
		return coroutine.yield()
	end,
	spawn = function(callback: any, ...: any): thread
		local stage = stageTask(coroutine.running())
		if stage then
			return stage.spawn(callback, ...)
		end
		return realTask.spawn(callback, ...)
	end,
	cancel = function(thread: thread)
		local stage = stageTask(thread)
		if stage then
			return stage.cancel(thread)
		end
		for index = #queue, 1, -1 do
			if queue[index].thread == thread then
				table.remove(queue, index)
			end
		end
		realTask.cancel(thread)
	end,
}, { __index = realTask })

Timers.os = setmetatable({
	clock = function(): number
		return if fake then now else realOs.clock()
	end,
	time = function(date: any?): number
		if fake and date == nil then
			-- now and clockAt carry the real clock's fraction, so whole steps can land a hair short.
			return math.floor(systemAt + (now - clockAt) + 1e-6)
		end
		return realOs.time(date)
	end,
}, { __index = realOs })

return Timers
