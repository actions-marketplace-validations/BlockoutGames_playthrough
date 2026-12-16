--!strict
-- The Instance contract: what Roblox's instances do that a unit-spec stage promises too (the
-- membrane, packages/backstage/src/membrane.luau). Written against an engine adapter, so the
-- same checks run on a stage (tests/backstage/contracts.spec.luau) and on the real engine in Studio
-- (tests/integration/contracts). Each check settles with advance, so it holds under deferred and
-- immediate events alike.

export type Engine = { game: any, Instance: any, Enum: any, advance: (seconds: number) -> () }

local SETTLE = 1 / 30

return function(test: any, expect: any, engine: () -> Engine)
	-- A folder of the check's own in Workspace, destroyed after it.
	local function scene(): (Engine, any)
		local e = engine()
		local folder = e.Instance.new("Folder")
		folder.Name = "Contract"
		folder.Parent = e.game:GetService("Workspace")
		return e, folder
	end

	test("Instance: a write fires Changed and GetPropertyChangedSignal", function()
		local e, folder = scene()
		local part = e.Instance.new("Part")
		local changed, named = {}, 0
		part.Changed:Connect(function(property: string)
			table.insert(changed, property)
		end)
		part:GetPropertyChangedSignal("Name"):Connect(function()
			named += 1
		end)
		part.Name = "Lamp"
		part.Name = "Lamp" -- the same value: no event
		e.advance(SETTLE)
		expect(table.find(changed, "Name")).never.toBeNil()
		expect(named).toBe(1)
		local parented = 0
		part.Parent = folder
		e.advance(SETTLE)
		part.AncestryChanged:Connect(function()
			parented += 1
		end)
		part.Parent = folder -- the same parent: no event
		e.advance(SETTLE)
		expect(parented).toBe(0)
		folder:Destroy()
	end)

	test("Instance: a value object's Changed fires with its new value, for Value only", function()
		local e, folder = scene()
		local value = e.Instance.new("IntValue", folder)
		local heard = {}
		value.Changed:Connect(function(new: any)
			table.insert(heard, new)
		end)
		value.Value = 3
		value.Name = "Count"
		e.advance(SETTLE)
		expect(heard).toEqual({ 3 })
		folder:Destroy()
	end)

	test("Instance: reparenting fires the tree's events on both sides", function()
		local e, folder = scene()
		local from, to = e.Instance.new("Folder", folder), e.Instance.new("Folder", folder)
		local part = e.Instance.new("Part", from)
		e.advance(SETTLE)
		local heard = {}
		local function note(label: string)
			return function(...: any)
				table.insert(heard, { label, ... })
			end
		end
		from.ChildRemoved:Connect(note("ChildRemoved"))
		folder.DescendantRemoving:Connect(note("DescendantRemoving"))
		to.ChildAdded:Connect(note("ChildAdded"))
		from.DescendantRemoving:Connect(note("FromDescendantRemoving"))
		to.DescendantAdded:Connect(note("ToDescendantAdded"))
		folder.DescendantAdded:Connect(note("DescendantAdded"))
		part.AncestryChanged:Connect(note("AncestryChanged"))
		part.Parent = to
		e.advance(SETTLE)
		local seen = {}
		for _, entry in heard do
			seen[entry[1]] = entry
		end
		expect(seen.ChildRemoved[2]).toBe(part)
		expect(seen.FromDescendantRemoving[2]).toBe(part)
		expect(seen.ChildAdded[2]).toBe(part)
		expect(seen.ToDescendantAdded[2]).toBe(part)
		-- The folder holding both sides keeps the part: it hears neither.
		expect(seen.DescendantRemoving).toBeNil()
		expect(seen.DescendantAdded).toBeNil()
		expect(seen.AncestryChanged[2]).toBe(part)
		expect(seen.AncestryChanged[3]).toBe(to)
		folder:Destroy()
	end)

	test("Instance: an attribute write fires AttributeChanged and GetAttributeChangedSignal", function()
		local e, folder = scene()
		local names, heard = {}, 0
		folder.AttributeChanged:Connect(function(name: string)
			table.insert(names, name)
		end)
		folder:GetAttributeChangedSignal("Coins"):Connect(function()
			heard += 1
		end)
		folder:SetAttribute("Coins", 5)
		folder:SetAttribute("Coins", 5)
		e.advance(SETTLE)
		expect(names).toEqual({ "Coins" })
		expect(heard).toBe(1)
		folder:Destroy()
	end)

	test("Instance: an attribute keeps a number whole, through GetAttributes and Clone", function()
		local e, folder = scene()
		local part = e.Instance.new("Part", folder)
		-- A Unix time in seconds, past a float's 24 bits and an integer's 32.
		folder:SetAttribute("At", 1797370558)
		part:SetAttribute("Big", 2 ^ 40 + 1)
		part:SetAttribute("Small", 3)
		expect(folder:GetAttribute("At")).toBe(1797370558)
		expect(folder:GetAttributes()).toEqual({ At = 1797370558 })
		local copy = folder:Clone()
		expect(copy:GetAttribute("At")).toBe(1797370558)
		expect(copy:FindFirstChild("Part"):GetAttribute("Big")).toBe(2 ^ 40 + 1)
		expect(copy:FindFirstChild("Part"):GetAttribute("Small")).toBe(3)
		local heard = 0
		folder:GetAttributeChangedSignal("At"):Connect(function()
			heard += 1
		end)
		folder:SetAttribute("At", 1797370559)
		folder:SetAttribute("At", 1797370559)
		e.advance(SETTLE)
		expect(heard).toBe(1)
		folder:SetAttribute("At", "later")
		expect(folder:GetAttribute("At")).toBe("later")
		copy:Destroy()
		folder:Destroy()
	end)

	test("Instance: Destroy leaves it readable, its Parent nil and locked, its connections gone", function()
		local e, folder = scene()
		local part = e.Instance.new("Part", folder)
		part.Name = "Gone"
		local connection = part.Changed:Connect(function() end)
		folder:Destroy()
		e.advance(SETTLE)
		expect(part.Name).toBe("Gone")
		expect(part.Parent).toBeNil()
		expect(folder.Parent).toBeNil()
		expect(connection.Connected).toBe(false)
		expect(function()
			folder.Parent = e.game:GetService("Workspace")
		end).toThrow("The Parent property of Contract is locked")
		folder.Parent = nil -- the parent it has: no change, so the lock does not refuse it
		folder:Destroy() -- again: nothing more happens
	end)

	test("Instance: Remove unparents it and its descendants, ClearAllChildren destroys the children", function()
		local e, folder = scene()
		local part = e.Instance.new("Part", folder)
		local attachment = e.Instance.new("Attachment", part)
		part:Remove()
		expect(part.Parent).toBeNil()
		expect(attachment.Parent).toBeNil()
		part.Parent = folder -- not locked, as after Destroy
		attachment.Parent = part
		folder:ClearAllChildren()
		expect(#folder:GetChildren()).toBe(0)
		expect(function()
			part.Parent = folder
		end).toThrow("is locked")
		folder:Destroy()
	end)

	test("Instance: fromExisting copies the instance alone", function()
		local e, folder = scene()
		local part = e.Instance.new("Part", folder)
		part.Name = "Original"
		e.Instance.new("Attachment", part)
		local copy = e.Instance.fromExisting(part)
		expect(copy.ClassName).toBe("Part")
		expect(copy.Name).toBe("Original")
		expect(copy.Parent).toBeNil()
		expect(#copy:GetChildren()).toBe(0)
		folder:Destroy()
	end)

	test("Instance: WaitForChild returns a child at once, waits for one, or gives nil after its timeout", function()
		local e, folder = scene()
		local event = e.Instance.new("BindableEvent", folder)
		expect(folder:WaitForChild(event.Name)).toBe(event)
		local found: { [string]: any } = { Late = "waiting", Never = "waiting" }
		event.Event:Connect(function(name: string, timeout: number)
			found[name] = folder:WaitForChild(name, timeout) or "none"
		end)
		event:Fire("Late", 5)
		event:Fire("Never", 0.1)
		e.advance(SETTLE)
		expect(found.Late).toBe("waiting")
		local late = e.Instance.new("Part")
		late.Name = "Late"
		late.Parent = folder
		e.advance(0.3)
		expect(found).toEqual({ Late = late, Never = "none" })
		folder:Destroy()
	end)

	test("Instance: a Once handler runs once and a disconnected one never", function()
		local e, folder = scene()
		local once, dropped = 0, 0
		folder.Changed:Once(function()
			once += 1
		end)
		folder.Changed
			:Connect(function()
				dropped += 1
			end)
			:Disconnect()
		folder.Name = "A"
		folder.Name = "B"
		e.advance(SETTLE)
		expect(once).toBe(1)
		expect(dropped).toBe(0)
		folder:Destroy()
	end)

	test("Instance: values convert as Roblox converts them", function()
		local e, folder = scene()
		local label = e.Instance.new("TextLabel")
		label.Text = 5 :: any
		expect(label.Text).toBe("5")
		local part = e.Instance.new("Part", folder)
		part.Material = "Neon" :: any
		expect(part.Material).toBe(Enum.Material.Neon)
		part.Material = Enum.Material.Wood.Value :: any
		expect(part.Material).toBe(Enum.Material.Wood)
		part.CFrame = CFrame.new(1, 2, 3)
		expect(part.Position).toBe(Vector3.new(1, 2, 3))
		part.Position = Vector3.new(4, 5, 6)
		expect(part.CFrame.Position).toBe(Vector3.new(4, 5, 6))
		folder:Destroy()
	end)

	test("Instance: refuses what Roblox refuses", function()
		local e, folder = scene()
		local frame = e.Instance.new("Frame", folder)
		expect(function()
			frame.AbsoluteSize = Vector2.one :: any
		end).toThrow("Unable to assign property AbsoluteSize. Property is read only")
		expect(function()
			frame.Size = "big" :: any -- the wrong type; the engines word it differently
		end).toThrow()
		expect(function()
			return (frame :: any).Nope
		end).toThrow("Nope is not a valid member of Frame")
		local remote = e.Instance.new("RemoteFunction", folder)
		expect(function()
			return (remote :: any).OnServerInvoke
		end).toThrow("OnServerInvoke is a callback member of RemoteFunction")
		expect(function()
			(frame :: any).MouseEnter = print
		end).toThrow("MouseEnter is not a valid member of Frame")
		expect(function()
			frame:GetPropertyChangedSignal("Nope")
		end).toThrow("Nope is not a valid property name.")
		expect(function()
			(frame :: any).Clone()
		end).toThrow("Expected ':' not '.' calling member function Clone")
		expect(function()
			(frame :: any).GetFullName()
		end).toThrow("Expected ':' not '.' calling member function GetFullName")
		expect(function()
			folder.Parent = frame
		end).toThrow("would result in circular reference")
		-- pcall'd, each is a string, as code matches on it
		local _, written = pcall(function()
			(frame :: any).Nope = 1
		end)
		local _, read = pcall(function()
			return (frame :: any).Nope
		end)
		local _, made = pcall(e.Instance.new, "Nope")
		expect({ written, read, made }).toEqual({
			'Nope is not a valid member of Frame "Workspace.Contract.Frame"',
			'Nope is not a valid member of Frame "Workspace.Contract.Frame"',
			'Unable to create an Instance of type "Nope"',
		})
		folder:Destroy()
	end)

	test("Instance: GetDescendants lists the tree in order, each child before what is inside it", function()
		local e, folder = scene()
		for _, name in { "A", "B" } do
			local child = e.Instance.new("Folder")
			child.Name = name
			e.Instance.new("Folder", child).Name = `{name}1`
			child.Parent = folder
		end
		local names = {}
		for _, item in folder:GetDescendants() do
			table.insert(names, item.Name)
		end
		expect(names).toEqual({ "A", "A1", "B", "B1" })
		folder:Destroy()
	end)

	test("Instance: a reference goes back to nil, and an EnumItem read is the one Enum names", function()
		local e, folder = scene()
		local part = e.Instance.new("Part", folder)
		local sign = e.Instance.new("SurfaceGui", folder)
		sign.Adornee = part
		sign.Adornee = nil
		expect(sign.Adornee).toBeNil()
		sign.Face = e.Enum.NormalId.Top
		local faces = { [e.Enum.NormalId.Top] = "top" }
		expect(faces[sign.Face]).toBe("top")
		local listed = nil
		for _, item in e.Enum.NormalId:GetEnumItems() do
			if item.Name == "Top" then
				listed = item
			end
		end
		expect(faces[listed :: any]).toBe("top")
		folder:Destroy()
	end)

	test("Instance: an EnumItem read, named or listed belongs to the Enum it comes from", function()
		local e, folder = scene()
		local sign = e.Instance.new("SurfaceGui", folder)
		sign.Face = e.Enum.NormalId.Top
		local face = sign.Face
		expect(face.EnumType == e.Enum.NormalId).toBe(true)
		expect(e.Enum.SortDirection.Descending.EnumType == e.Enum.SortDirection).toBe(true)
		expect(e.Enum.NormalId:GetEnumItems()[1].EnumType == e.Enum.NormalId).toBe(true)
		expect(face:IsA("NormalId")).toBe(true)
		expect(face:IsA("Material")).toBe(false)
		expect({ typeof(face), face.Name, face.Value, tostring(face) }).toEqual({
			"EnumItem",
			"Top",
			Enum.NormalId.Top.Value,
			"Enum.NormalId.Top",
		})
		folder:Destroy()
	end)

	test("Instance: ContentText is the Text a player reads", function()
		local e = engine()
		local label = e.Instance.new("TextLabel")
		label.Text = "<b>Coins</b> &lt;5&gt;<br/>left"
		expect(label.ContentText).toBe("<b>Coins</b> &lt;5&gt;<br/>left")
		label.RichText = true
		expect(label.ContentText).toBe("Coins <5>\nleft")
	end)

	test("Instance: a server's game says it is not loaded, and its clock is Unix time that moves on", function()
		local e = engine()
		expect(e.game:IsLoaded()).toBe(false)
		local workspace = e.game:GetService("Workspace")
		local before = workspace:GetServerTimeNow()
		expect(math.abs(before - os.time())).toBeLessThan(5)
		e.advance(0.5)
		expect(workspace:GetServerTimeNow() - before).toBeGreaterThanOrEqual(0.4)
	end)

	test("RaycastParams: a new one has Roblox's defaults", function()
		local params = RaycastParams.new()
		expect(typeof(params)).toBe("RaycastParams")
		expect(params.FilterType).toBe(Enum.RaycastFilterType.Exclude)
		expect(#params.FilterDescendantsInstances).toBe(0)
		expect(params.IgnoreWater).toBe(false)
		expect(params.CollisionGroup).toBe("Default")
		expect(params.RespectCanCollide).toBe(false)
	end)

	test("OverlapParams: a new one has Roblox's defaults", function()
		local params = OverlapParams.new()
		expect(typeof(params)).toBe("OverlapParams")
		expect(params.FilterType).toBe(Enum.RaycastFilterType.Exclude)
		expect(#params.FilterDescendantsInstances).toBe(0)
		expect(params.ExcludeInstances).toBeNil()
		expect(params.IncludeInstances).toBeNil()
		expect(params.CollisionGroup).toBe("Default")
		expect(params.RespectCanCollide).toBe(false)
		expect(params.BruteForceAllSlow).toBe(false)
		expect(params.MaxParts).toBe(0)
		expect(params.Tolerance).toBe(0)
	end)

	test("RaycastParams, OverlapParams: the filter list is a copy, added to with AddToFilter", function()
		local e = engine()
		local first, second, third = e.Instance.new("Part"), e.Instance.new("Part"), e.Instance.new("Part")
		for _, params in { RaycastParams.new(), OverlapParams.new() } :: { any } do
			local given = { first }
			params.FilterDescendantsInstances = given
			table.insert(given, second) -- the params kept a copy
			table.insert(params.FilterDescendantsInstances, second) -- and give one
			expect(params.FilterDescendantsInstances).toEqual({ first })
			params:AddToFilter(second)
			params:AddToFilter({ third })
			expect(params.FilterDescendantsInstances).toEqual({ first, second, third })
			expect(function()
				return params.Nope
			end).toThrow("Nope is not a valid member of")
		end
	end)
end
