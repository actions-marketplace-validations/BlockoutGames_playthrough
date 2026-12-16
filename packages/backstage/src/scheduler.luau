--!strict
-- The clock and task scheduler of a cloud's stages. Time moves only with advance: frames at the
-- cloud's frame rate (60 Hz unless it says), on a fixed grid of the clock however advance slices
-- it, each running `frame` (every stage's frame events), then the waits and delays due, then
-- deferred work. `task` and the
-- clocks (os.clock, os.time, os.date, tick, time, elapsedTime) read this clock; os.clock also
-- moves a tenth of a microsecond with every read, as a CPU clock moves between two reads.
--
-- Keeps: task.spawn, defer, delay, wait, cancel (synchronize and desynchronize do nothing),
-- threads resumed in time order, at least one frame per wait. A thread is the stage's when the
-- stage started it or when it runs inside one that is (a coroutine.wrap a stage thread made, as
-- evaera's Promise does): a wait there yields it. A wait on any other thread (the spec's own)
-- advances the clock instead of yielding, as `block` does for a signal's Wait and WaitForChild there. An error in a stage thread
-- is kept and raised by the stage call that ran it (see `raise`), and told to the stage whose
-- thread it was (`as`): each stage creates its threads through a view of the cloud's scheduler
-- that marks them its own. Does not claim Roblox's frame budget, throttling or parallel Luau.

local scheduler = {}

local UPTIME = 1000
-- os.clock's step between two reads at one stage time: Roblox's is a CPU clock that always moves.
local TICK = 1e-7
-- Deferred work run by one flush before it gives up: work that defers itself forever.
local LIMIT = 100000
-- Stage seconds a wait on the spec's own thread moves the clock before it gives up.
local BLOCK_LIMIT = 600

-- A stage, as its threads' errors reach it: `failed` hears each, except in threads made while
-- `reporting` (its ScriptContext.Error handlers), so a failing handler does not fire it again.
export type Owner = { failed: (problem: any, thread: thread) -> (), reporting: boolean }

type Timer = { at: number, order: number, thread: thread, args: { n: number, [number]: any }, since: number? }

export type Scheduler = {
	now: () -> number, -- seconds since the stage began
	unixTime: () -> number, -- os.time's value, with its fraction
	task: { [string]: any },
	os: { [string]: any },
	spawn: (callback: any, ...any) -> thread,
	defer: (callback: any, ...any) -> thread,
	resume: (thread: thread, ...any) -> (),
	owns: (thread: thread) -> boolean,
	suspend: (what: string) -> ...any, -- yields a stage thread until something resumes it
	-- Yields a stage thread to the next resumption point, as a call that waits on Roblox's
	-- servers does at the least; on the spec's own thread it returns at once.
	pause: () -> (),
	-- On the spec's own thread: moves the clock a frame at a time until `ready()`.
	block: (what: string, ready: () -> boolean) -> (),
	-- `frames` false: no frames, the clock jumping from one timer due to the next.
	advance: (seconds: number, frames: boolean?) -> (),
	flush: () -> (),
	raise: () -> (),
	stats: () -> (number, number), -- threads waiting, timers pending
	frameTime: number, -- seconds per frame: 1 / the frame rate
	-- Waits and delays pending, and the seconds until the first and the last of them is due.
	timers: () -> (number, number?, number?),
	-- This scheduler, its spawn, defer and task marking the threads they make as `owner`'s.
	as: (owner: Owner) -> Scheduler,
}

-- `start`: the Unix time the clock starts at (now by default).
-- `frameRate` (60 by default): frames a second. Fewer make long simulations cheaper, as a server
-- running at that rate would: every wait still lasts at least a frame and resumes at the first
-- frame due, so timings coarsen to the frame.
function scheduler.new(frame: (dt: number) -> (), frameRate: number?, start: number?): Scheduler
	assert(
		frameRate == nil or (type(frameRate) == "number" and frameRate > 0 and frameRate < math.huge),
		"frameRate is frames a second, more than 0"
	)
	local FRAME = 1 / (frameRate or 60)
	local now = 0
	local epoch = start or os.time()
	local timers: { Timer } = {}
	local deferred: { { thread: thread, args: { n: number, [number]: any } } } = {}
	local owned: { [thread]: boolean } = setmetatable({}, { __mode = "k" }) :: any
	local owners: { [thread]: Owner? } = setmetatable({}, { __mode = "k" }) :: any
	local suspended: { [thread]: string } = setmetatable({}, { __mode = "k" }) :: any
	local errors: { string } = {}
	local order = 0
	local inside: thread? = nil -- the stage thread `resume` is running, if any

	-- Whether `thread` is the stage's; a coroutine running inside a stage thread becomes one.
	local function owns(thread: thread): boolean
		if owned[thread] then
			return true
		elseif inside == nil or thread ~= coroutine.running() then
			return false
		end
		owned[thread] = true
		owners[thread] = owners[inside :: thread]
		return true
	end

	local function threadOf(callback: any, owner: Owner?): thread
		local thread = if type(callback) == "thread" then callback else coroutine.create(callback)
		owned[thread] = true
		owners[thread] = if owner and not owner.reporting then owner else nil
		return thread
	end

	local function resume(thread: thread, ...: any)
		owned[thread] = true
		suspended[thread] = nil
		if coroutine.status(thread) ~= "suspended" then
			return
		end
		local outer = inside
		inside = thread
		local ok, problem = coroutine.resume(thread, ...)
		inside = outer
		if ok and coroutine.status(thread) == "suspended" and debug.info(thread, 1, "s") == "__mlua_async_poll" then
			-- A Lune call that waits (fs, net, process): Lune would resume it outside the stage.
			ok, problem =
				false, "it waited on Lune's own scheduler (an @lune/ call that yields), which a stage cannot resume"
		end
		if not ok then
			table.insert(errors, debug.traceback(thread, tostring(problem)))
			local owner = owners[thread]
			if owner then
				owner.failed(problem, thread)
			end
		end
	end

	local function schedule(seconds: number, thread: thread, args: { n: number, [number]: any }, since: number?)
		order += 1
		table.insert(timers, { at = now + seconds, order = order, thread = thread, args = args, since = since })
	end

	-- Takes the earliest timer due by `limit` (the first scheduled among equals).
	local function take(limit: number): Timer?
		local best: Timer?, at = nil, 0
		for index, timer in timers do
			if
				timer.at <= limit + 1e-9
				and (best == nil or timer.at < best.at or (timer.at == best.at and timer.order < best.order))
			then
				best, at = timer, index
			end
		end
		if best then
			table.remove(timers, at)
		end
		return best
	end

	local function flush()
		for _ = 1, LIMIT do
			local item = table.remove(deferred, 1)
			if not item then
				return
			end
			resume(item.thread, table.unpack(item.args, 1, item.args.n))
		end
		error(`ran {LIMIT} deferred threads and more are queued: does deferred work defer itself forever?`, 0)
	end

	local function fire(timer: Timer)
		if timer.since then
			resume(timer.thread, now - timer.since)
		else
			resume(timer.thread, table.unpack(timer.args, 1, timer.args.n))
		end
		flush()
	end

	local function runDue()
		while true do
			local timer = take(now)
			if not timer then
				return
			end
			fire(timer)
		end
	end

	local self: Scheduler
	local task = {}
	-- The task library whose new threads are `owner`'s.
	local function tasksOf(owner: Owner?): { [string]: any }
		local own = table.clone(task)
		function own.spawn(callback: any, ...: any): thread
			local thread = threadOf(callback, owner)
			resume(thread, ...)
			return thread
		end
		function own.defer(callback: any, ...: any): thread
			local thread = threadOf(callback, owner)
			table.insert(deferred, { thread = thread, args = table.pack(...) })
			return thread
		end
		function own.delay(seconds: number?, callback: any, ...: any): thread
			local thread = threadOf(callback, owner)
			schedule(math.max(seconds or 0, 0), thread, table.pack(...))
			return thread
		end
		return table.freeze(own)
	end
	function task.wait(seconds: number?): number
		local wanted = math.max(if seconds and seconds == seconds then seconds else 0, FRAME)
		local running = coroutine.running()
		if not owns(running) then
			if wanted > BLOCK_LIMIT then
				error(`task.wait({seconds}) on the spec's own thread waits past {BLOCK_LIMIT} seconds`, 2)
			end
			local started = now
			self.advance(wanted)
			return now - started
		end
		schedule(wanted, running, { n = 0 }, now)
		suspended[running] = "task.wait"
		return coroutine.yield()
	end
	function task.cancel(thread: thread)
		for index = #timers, 1, -1 do
			if timers[index].thread == thread then
				table.remove(timers, index)
			end
		end
		for index = #deferred, 1, -1 do
			if deferred[index].thread == thread then
				table.remove(deferred, index)
			end
		end
		suspended[thread] = nil
		if coroutine.status(thread) == "suspended" then
			coroutine.close(thread)
		end
	end
	function task.synchronize() end
	function task.desynchronize() end
	local unowned = tasksOf(nil)

	local function unixTime(): number
		return epoch + now
	end

	local lastClock = 0
	local clock = setmetatable({
		-- A server that has run a while: code such as ProfileStore throttles on os.clock() > n.
		-- Each read is later than the one before (Fusion recomputes only what changed since its
		-- last read), and the stage's time once the clock moves past those steps.
		clock = function(): number
			lastClock = math.max(UPTIME + now, lastClock + TICK)
			return lastClock
		end,
		time = function(date: any?): number
			return if date == nil then math.floor(unixTime()) else os.time(date)
		end,
		date = function(format: string?, time: number?): any
			return os.date(format, time or math.floor(unixTime()))
		end,
	}, { __index = os })

	self = {
		now = function(): number
			return now
		end,
		unixTime = unixTime,
		task = unowned,
		os = clock :: any,
		spawn = unowned.spawn,
		defer = unowned.defer,
		resume = resume,
		owns = owns,
		suspend = function(what: string): ...any
			suspended[coroutine.running()] = what
			return coroutine.yield()
		end,
		pause = function()
			local running = coroutine.running()
			if owns(running) then
				table.insert(deferred, { thread = running, args = { n = 0 } })
				coroutine.yield()
			end
		end,
		block = function(what: string, ready: () -> boolean)
			local waited = 0
			while not ready() do
				if waited >= BLOCK_LIMIT then
					error(`{what} waited {BLOCK_LIMIT} seconds on the spec's own thread and nothing came`, 3)
				end
				self.advance(FRAME)
				waited += FRAME
			end
		end,
		advance = function(seconds: number, frames: boolean?)
			assert(type(seconds) == "number" and seconds >= 0, "advance(seconds): seconds must be 0 or more")
			local finish = now + seconds
			flush()
			runDue()
			if frames == false then
				-- No frames: the clock jumps to each wait and delay due on the way, in order.
				local timer = take(finish)
				while timer do
					now = math.max(now, timer.at)
					fire(timer)
					timer = take(finish)
				end
				now = finish
				return
			end
			-- Frames fall on multiples of FRAME (within a millionth of one, for float drift).
			local index = math.floor(now / FRAME + 1e-6) + 1
			while index * FRAME <= finish + FRAME * 1e-6 do
				now = index * FRAME
				frame(FRAME)
				flush()
				runDue()
				index += 1
			end
			now = finish
			runDue()
		end,
		flush = flush,
		frameTime = FRAME,
		raise = function()
			local first = errors[1]
			if first then
				table.clear(errors)
				error(`a stage thread failed: {first}`, 0)
			end
		end,
		timers = function(): (number, number?, number?)
			local first, last = nil, nil
			for _, timer in timers do
				first = math.min(first or math.huge, timer.at - now)
				last = math.max(last or -math.huge, timer.at - now)
			end
			return #timers, first, last
		end,
		stats = function(): (number, number)
			local waiting, pending = 0, #deferred
			for thread in suspended do
				waiting += if coroutine.status(thread) == "suspended" then 1 else 0
			end
			for _, timer in timers do
				pending += if timer.since then 0 else 1
			end
			return waiting, pending
		end,
		as = function(owner: Owner): Scheduler
			local view = table.clone(self)
			view.task = tasksOf(owner)
			view.spawn = view.task.spawn
			view.defer = view.task.defer
			return view
		end,
	}
	return self
end

return scheduler
