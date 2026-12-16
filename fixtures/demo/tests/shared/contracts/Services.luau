--!strict
-- The services contract: what the built-in stand-ins of a unit-spec stage promise about Roblox's
-- services (packages/backstage/src/builtins): bindables, remotes fired from the server,
-- HttpService's JSON and GUIDs, CollectionService's tags, TweenService's end values and
-- RunService's answers on a server. Written against an engine adapter, so the same checks run on a
-- stage (tests/backstage/contracts.spec.luau) and on the real engine (tests/integration/contracts). Each check settles
-- with advance.

export type Engine = { game: any, Instance: any, advance: (seconds: number) -> () }

local SETTLE = 1 / 30

return function(test: any, expect: any, engine: () -> Engine)
	local function scene(): (Engine, any)
		local e = engine()
		local folder = e.Instance.new("Folder")
		folder.Name = "Contract"
		folder.Parent = e.game:GetService("Workspace")
		return e, folder
	end

	test("Bindables: Fire reaches Event with its arguments, Invoke returns what OnInvoke returns", function()
		local e, folder = scene()
		local event = e.Instance.new("BindableEvent", folder)
		local heard = {}
		event.Event:Connect(function(...: any)
			heard = { ... }
		end)
		event:Fire("coins", 5)
		e.advance(SETTLE)
		expect(heard).toEqual({ "coins", 5 })
		local fn = e.Instance.new("BindableFunction", folder)
		fn.OnInvoke = function(value: number)
			return value * 2
		end
		expect(fn:Invoke(21)).toBe(42)
		folder:Destroy()
	end)

	test("Remotes: the server fires to clients, and FireServer is refused there", function()
		local e, folder = scene()
		local remote = e.Instance.new("RemoteEvent", folder)
		remote:FireAllClients("hello")
		expect(function()
			remote:FireServer("hello")
		end).toThrow("FireServer can only be called from the client")
		folder:Destroy()
	end)

	test("HttpService: JSON round-trips, a mixed table is refused, GUIDs have their shape", function()
		local e = engine()
		local http = e.game:GetService("HttpService")
		local value = { name = "Ada", scores = { 3, 1, 2 } }
		expect(http:JSONDecode(http:JSONEncode(value))).toEqual(value)
		-- An array stops at its first nil, and keys beside it are dropped.
		-- selene: allow(mixed_table) -- the point of the check
		expect(http:JSONEncode({ 1, key = 2 })).toBe("[1]")
		expect(http:JSONEncode({ [1] = 1, [3] = 3 })).toBe("[1]")
		-- What JSON cannot hold (functions, Instances, datatypes) is written as null.
		expect(http:JSONEncode({ f = print })).toBe('{"f":null}')
		expect(http:JSONEncode({ e.game, Vector3.one })).toBe("[null,null]")
		-- A table met twice is written twice; a table inside itself errors.
		local shared = { 1 }
		expect(http:JSONEncode({ shared, shared })).toBe("[[1],[1]]")
		local cyclic = {}
		cyclic.self = cyclic
		expect(function()
			http:JSONEncode(cyclic)
		end).toThrow("cyclic")
		expect(function()
			http:JSONDecode("{")
		end).toThrow("Can't parse JSON")
		local hex = "%x%x%x%x"
		expect(string.match(http:GenerateGUID(false), `^{hex}{hex}%-{hex}%-{hex}%-{hex}%-{hex}{hex}{hex}$`)).never.toBeNil()
		expect(string.match(http:GenerateGUID(), "^{.+}$")).never.toBeNil()
	end)

	test("CollectionService: tags in the game are found and announced, coming and going", function()
		local e, folder = scene()
		local tags = e.game:GetService("CollectionService")
		local tag = `Contract{math.random(1, 1e6)}`
		local added, removed = {}, {}
		tags:GetInstanceAddedSignal(tag):Connect(function(instance: any)
			table.insert(added, instance)
		end)
		tags:GetInstanceRemovedSignal(tag):Connect(function(instance: any)
			table.insert(removed, instance)
		end)
		local tagged = e.Instance.new("Part", folder)
		tags:AddTag(tagged, tag)
		local outside = e.Instance.new("Part")
		outside:AddTag(tag)
		e.advance(SETTLE)
		expect(tags:GetTagged(tag)).toEqual({ tagged })
		expect(added).toEqual({ tagged })
		expect(tags:HasTag(tagged, tag)).toBe(true)
		expect(tags:GetTags(tagged)).toEqual({ tag })
		expect(table.find(tags:GetAllTags(), tag)).never.toBeNil()
		outside.Parent = folder
		tags:RemoveTag(tagged, tag)
		e.advance(SETTLE)
		expect(added).toEqual({ tagged, outside })
		expect(removed).toEqual({ tagged })
		folder:Destroy()
		e.advance(SETTLE)
		expect(removed).toEqual({ tagged, outside })
	end)

	test("RunService: a server is the server, not a client, and running", function()
		local run = engine().game:GetService("RunService")
		expect(run:IsServer()).toBe(true)
		expect(run:IsClient()).toBe(false)
		expect(run:IsRunning()).toBe(true)
	end)

	test("TweenService: a played tween ends at its goals and fires Completed", function()
		local e, folder = scene()
		local part = e.Instance.new("Part", folder)
		local tween = e.game:GetService("TweenService"):Create(part, TweenInfo.new(0.1), { Transparency = 1 })
		local completed = {}
		tween.Completed:Connect(function(state: any)
			table.insert(completed, state)
		end)
		tween:Play()
		e.advance(0.3)
		expect(part.Transparency).toBe(1)
		-- Play on a playing tween goes on from where it is, not from the start.
		local again = e.game:GetService("TweenService"):Create(part, TweenInfo.new(0.4), { Transparency = 0 })
		again:Play()
		e.advance(0.2)
		again:Play()
		e.advance(0.3)
		expect(again.PlaybackState).toBe(Enum.PlaybackState.Completed)
		expect(tween.PlaybackState).toBe(Enum.PlaybackState.Completed)
		expect(completed).toEqual({ Enum.PlaybackState.Completed })
		folder:Destroy()
	end)

	test("TweenService: GetValue eases by each style and direction", function()
		local tweens = engine().game:GetService("TweenService")
		-- At alpha 0.3 and 0.8: In, Out, InOut, as Studio gives them: Penner's curves (easings.net), but
		-- Back's InOut keeps Back's constant and Elastic's period is 4/13.
		local expected = {
			Linear = { 0.3, 0.8, 0.3, 0.8, 0.3, 0.8 },
			Sine = { 0.108993, 0.690983, 0.45399, 0.951057, 0.206107, 0.904508 },
			Quad = { 0.09, 0.64, 0.51, 0.96, 0.18, 0.92 },
			Cubic = { 0.027, 0.512, 0.657, 0.992, 0.108, 0.968 },
			Quart = { 0.0081, 0.4096, 0.7599, 0.9984, 0.0648, 0.9872 },
			Quint = { 0.00243, 0.32768, 0.83193, 0.99968, 0.03888, 0.99488 },
			Exponential = { 0.007812, 0.25, 0.875, 0.996094, 0.03125, 0.992188 },
			Circular = { 0.046061, 0.4, 0.714143, 0.979796, 0.1, 0.958258 },
			Back = { -0.0802, 0.294198, 0.907132, 1.046451, -0.014514, 1.049676 },
			Bounce = { 0.069375, 0.6975, 0.680625, 0.94, 0.045, 0.88625 },
			Elastic = { -0.001222, -0.146946, 0.876539, 1.00316, -0.009657, 0.99257 },
		}
		for style, values in expected do
			local index = 0
			for _, direction in { "In", "Out", "InOut" } do
				for _, alpha in { 0.3, 0.8 } do
					index += 1
					local value = tweens:GetValue(alpha, Enum.EasingStyle[style], Enum.EasingDirection[direction])
					expect({ style, direction, alpha, math.round(value * 1e4) / 1e4 }).toEqual({
						style,
						direction,
						alpha,
						math.round(values[index] * 1e4) / 1e4,
					})
				end
			end
		end
	end)

	test("TweenService: a tween's values move between start and goals as it plays", function()
		local e, folder = scene()
		local part = e.Instance.new("Part", folder)
		local info = TweenInfo.new(1, Enum.EasingStyle.Linear, Enum.EasingDirection.In, 0, true)
		e.game:GetService("TweenService"):Create(part, info, { Transparency = 1 }):Play()
		e.advance(0.5)
		expect(part.Transparency).toBeGreaterThan(0.2)
		expect(part.Transparency).toBeLessThan(0.8)
		-- Reversing, it comes back to where it started.
		e.advance(2)
		expect(part.Transparency).toBe(0)
		folder:Destroy()
	end)
end
