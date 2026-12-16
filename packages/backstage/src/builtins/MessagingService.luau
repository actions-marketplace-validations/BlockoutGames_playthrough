--!strict
-- MessagingService across the stages of one cloud. Keeps: SubscribeAsync(topic, callback) returns
-- a connection (Disconnect, Connected); PublishAsync(topic, data) hands every subscription of the
-- topic in every server stage on the cloud a copy, as { Data, Sent } (Sent: the cloud's Unix time),
-- delivered at the next advance, never inside the publish. Both yield a stage thread to the next
-- resumption point before they answer, as Roblox's do (on the spec's own thread, at once). Server
-- only. Does not claim Roblox's delivery delay, ordering, the 1 kB size limit or rate limits;
-- stage:stub makes calls fail.

local Engine = require("../engine")

local function copy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local result = {}
	for key, item in value do
		result[key] = copy(item)
	end
	return result
end

return function(engine: Engine.Engine)
	local cloud, scheduler = engine.cloud, engine.scheduler
	local topics: { [string]: any } = {} -- this stage's signal per topic

	local function serverOnly(method: string)
		if engine.side ~= "server" then
			error(`MessagingService:{method} can only be called from the server`, 3)
		end
	end
	local function topicName(topic: any, method: string): string
		if type(topic) ~= "string" or topic == "" then
			error(`MessagingService:{method}: the topic is a non-empty string`, 3)
		end
		return topic
	end

	engine.builtin("MessagingService", {
		SubscribeAsync = function(_, topic: string, callback: (message: any) -> ()): any
			serverOnly("SubscribeAsync")
			local name = topicName(topic, "SubscribeAsync")
			scheduler.pause()
			local signal = topics[name]
			if signal == nil then
				signal = engine.hub.new(`MessagingService {name}`)
				topics[name] = signal
				local deliveries = cloud.topics[name] or {}
				cloud.topics[name] = deliveries
				table.insert(deliveries, function(message: any)
					engine.hub.fire(signal, message)
				end)
			end
			return signal:Connect(callback)
		end,
		PublishAsync = function(_, topic: string, data: any)
			serverOnly("PublishAsync")
			local name = topicName(topic, "PublishAsync")
			scheduler.pause()
			for _, deliver in (cloud.topics[name] or {}) :: { (any) -> () } do
				scheduler.task.delay(0, deliver, { Data = copy(data), Sent = scheduler.unixTime() })
			end
		end,
	})
end
