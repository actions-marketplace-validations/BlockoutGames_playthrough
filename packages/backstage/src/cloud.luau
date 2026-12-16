--!strict
-- What the stages of one game share, as its servers share Roblox's cloud: one clock and
-- scheduler (time passes for every stage at once, and advancing any of them runs every stage's
-- frames), the DataStores, MessagingService's topics and MemoryStoreService's structures.
-- Playthrough.cloud() makes one for several stages; a stage given none gets its own.
--
-- Keeps nothing per server: a stage joining late sees the cloud's clock as it is. Does not claim
-- Roblox's delivery delays, throttling or outages; a spec makes calls fail with stage:stub or
-- stage:dataStores().fail.

local Scheduler = require("./scheduler")

local cloud = {}

export type Cloud = {
	scheduler: Scheduler.Scheduler,
	dataStores: any, -- what the host's DataStores module made: the stores and their levers
	-- MessagingService: each subscribed stage's delivery, by topic.
	topics: { [string]: { (message: any) -> () } },
	-- MemoryStoreService: each structure's state, by "<Kind>/<name>".
	memory: { [string]: any },
	-- Each stage's frame list, run by every advance.
	frames: { { (dt: number) -> () } },
}

local clouds: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any

-- `DataStores` is the host's DataStores module (Playthrough's runtime has one): its
-- `new(nil, now)` makes the stores, on the cloud's clock in milliseconds. `frameRate`: the
-- stages' frames a second (scheduler.luau), 60 by default. `now`: the moment its clock starts
-- at, a DateTime or a Unix time in seconds; the real time by default.
function cloud.new(DataStores: any, frameRate: number?, now: any): Cloud
	local millis = if type(now) == "table" then now.UnixTimestampMillis else nil
	local start = if type(now) == "number" then now elseif type(millis) == "number" then millis / 1000 else nil
	assert(now == nil or start ~= nil, "now is a DateTime or a Unix time in seconds")
	local made: Cloud
	local scheduler = Scheduler.new(function(dt: number)
		cloud.frame(made, dt)
	end, frameRate, start)
	made = {
		scheduler = scheduler,
		dataStores = DataStores.new(nil, function(): number
			return math.floor(scheduler.unixTime() * 1000)
		end),
		topics = {},
		memory = {},
		frames = {},
	}
	clouds[made] = true
	return setmetatable(made :: any, {
		__metatable = "Cloud",
		__tostring = function()
			return "Cloud"
		end,
	})
end

function cloud.is(value: any): boolean
	return clouds[value] == true
end

-- Every frame of every stage on the cloud, in the order they joined.
function cloud.frame(self: Cloud, dt: number)
	for _, frames in table.clone(self.frames) do
		for _, frame in frames do
			frame(dt)
		end
	end
end

return cloud
