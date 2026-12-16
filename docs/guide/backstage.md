# Unit specs with Backstage

`Playthrough.backstage()` runs your game's own modules in Lune, on Backstage, a small Roblox
engine. A stage is one side of the game: a server, or a client with its `LocalPlayer`. It has its
own `game` built from your Rojo sourcemap (with the `$properties` your project file gives its
instances, as Rojo reads them: an Enum by name, numbers, strings, booleans, `Vector3`, `Vector2`
or `Color3` as arrays, a `CFrame` as 12 numbers, a `Font` by its fields, and the explicit forms
such as `{ "CFrame": { "position": [...], "orientation": [...] } }`, `{ "UDim2": [[0.5, 10], [1,
0]] }`, `{ "Enum": 288 }` or `{ "Color3uint8": [255, 0, 0] }`; a part's `Position` moves its
`CFrame`, as on Roblox), its own module cache, its own
clock. Unit specs only:
at the integration and end-to-end levels the engine is real, and `backstage()` errors there.

Backstage lives in [`packages/backstage`](../../packages/backstage) and needs nothing from the
rest of Playthrough. It will move to a repository of its own, with Playthrough depending on it
([roadmap](../roadmap.md)).

```luau
local stage = Playthrough.backstage()                   -- a server
local Shop = stage:require("src/server/Services/Shop.luau")
local player = stage:join(7)
Shop.buy(player, "sword")
expect(player:GetAttribute("Coins")).toBe(90)
```

## What it gives

- **Real instances.** Every `Instance` is one of Lune's (`@lune/roblox`), so class names,
  properties, defaults, attributes, tags, `Clone` and `FindFirstChild` are Roblox's own. Code
  holds a stand-in that forwards to it; `typeof` says `"Instance"`.
- **Every event, by Roblox's reflection.** `Changed`, `GetPropertyChangedSignal`,
  `ChildAdded`/`ChildRemoved`, `DescendantAdded`/`DescendantRemoving`, `AncestryChanged`,
  `Destroying`, `AttributeChanged` and `GetAttributeChangedSignal` fire when code writes through
  them. They run at once or deferred, as your project file's `Workspace.SignalBehavior` says;
  `backstage({ signals = "immediate" })` overrides it. When it says nothing a stage defers, as
  places made from Studio's templates are set to. Roblox's own `Default` still runs as
  `Immediate` ([Deferred events](https://create.roblox.com/docs/scripting/events/deferred)), so a
  place Rojo builds from a project that sets nothing runs immediate on Roblox: set
  `SignalBehavior` in the project file and the stage and Roblox agree. Deferred handlers run at
  the next resumption point, and every stage call (`join`, `fire`, `set`, `advance`...) ends at
  one, so they have run when the call returns.
- **Roblox's rules where Lune is looser or stricter.** `Destroy` leaves an instance readable with
  its `Parent` locked and its connections gone (setting the `Parent` it has, `nil`, is no change,
  so Roblox lets it pass, as Fusion's cleanup relies on); read-only properties refuse writes; a callback
  (`OnServerInvoke`) cannot be read back; `Text = 5` becomes `"5"`; an attribute keeps a whole number whole (a Unix time, `2 ^ 40`), where
  Lune's own would round it; `Material = "Neon"` becomes
  the Enum item; a part's `Position` moves its `CFrame`; a reference (`Adornee`) goes back to
  `nil`; each EnumItem is one value, so a table keyed by one finds it, and belongs to its Enum
  (`item.EnumType == Enum.SortDirection`, `item:IsA("SortDirection")`). The stage's code holds
  the stage's own EnumItems, which reach Lune and your stubs as Lune's; `expect` counts one of
  each as the same item, but a spec calling the stage's modules straight with an EnumItem passes
  `stage.Enum`'s (`stage.Enum.KeyCode.E`), which is the Enum the stage's code sees. Lune's own
  datatypes' fields (`font.Weight`) give Lune's. `GetDescendants` is in
  tree order; a label's `ContentText` is its `Text` as a player reads it (rich text tags out),
  and its `LocalizedText` its `Text` (a stage translates nothing); an asset id (`Image`,
  `SoundId`, `Texture`, `MeshId`...) reads Roblox's default, `""` but for the few Roblox fills (a
  `Sky`'s, a `ScrollingFrame`'s images, a `ParticleEmitter`'s sparkles), and keeps in step with its
  `Content` twin as Roblox does: `Image = "rbxassetid://1"` makes `ImageContent`
  `Content.fromUri("rbxassetid://1")`, and the other way round; a
  ModuleScript the code made at run time runs its `Source` when required; a client's game `IsLoaded` (a server's says false, as Studio's does); the game is an unpublished
  place (`PlaceId`, `GameId`, `CreatorId`, `PlaceVersion` 0, `PrivateServerId` `""`) until `stage:set`
  says otherwise; and
  `workspace:GetServerTimeNow()` is the clock's Unix time. `RaycastParams.new()` and
  `OverlapParams.new()` have Roblox's properties and defaults (`FilterType` Exclude,
  `CollisionGroup` "Default", `MaxParts` 0...), refuse a member they lack, and hand
  `FilterDescendantsInstances` out as a copy, so code adds to it with `AddToFilter(instance or list)`;
  Workspace's spatial queries take them (below). `settings()` (also `stage.settings`) is
  Studio's GlobalSettings, with its `Network` settings, and in a `plugin = true` stage its
  `Studio` settings: stub `StudioTheme`'s `GetColor` for `settings().Studio.Theme`, and
  `stage:fire` its `ThemeChanged`. `UserSettings():GetService("UserGameSettings")`, also
  `UserSettings().GameSettings` (and the spec's `stage.UserSettings()`), has
  `SavedQualityLevel` (Automatic until code or `stage:set` changes it). `Random` (`new(seed?)`,
  `NextNumber`, `NextInteger`, `NextUnitVector`, `Shuffle`, `Clone`) gives one sequence per seed,
  its own, not Roblox's numbers; `FloatCurveKey`, `Path2DControlPoint` (with Path2D's
  `SetControlPoints`, `GetControlPoints`, `GetControlPoint`) and `DateTime` are there, and a
  `TextChatMessage`'s `Timestamp` is the Unix epoch until `stage:set` gives it one.
  `TeleportOptions` has `ReservedServerId`, `ServerInstanceId`, `ShouldReserveServer` and
  `SetTeleportData`/`GetTeleportData` (nothing teleports: stub TeleportService's methods). A new
  `InputObject` reads Roblox's defaults (`KeyCode.Unknown`, `UserInputType.None`, a zero `Delta`), a
  Player's `MembershipType` is `None` and UserInputService's `PreferredInput` is `KeyboardAndMouse`
  until `stage:set` gives the instance, or its class, another. A datatype
  given a stage instance takes the instance behind it (`Content.fromObject(capture)`).
- **Time that moves only when you say.** `stage:advance(seconds)` runs 60 Hz frames, on a
  fixed grid of the clock however you slice `advance`:
  RunService's events (`PreRender` on the client, `Stepped`, `Heartbeat`...), then the
  `task.wait` and `task.delay` threads due, then deferred work. `os.clock`, `os.time`, `tick`,
  `time` and `DateTime.now` read the stage's clock (and `DateTime`'s `FormatUniversalTime` and
  `FormatLocalTime` take Roblox's tokens, in English: `"en-us"` or `"en"`); `os.clock` also moves a tenth of a
  microsecond with every read, as Roblox's CPU clock does between two reads (Fusion recomputes
  only what changed after its last read). A wait on the spec's own thread
  (`task.wait`, a signal's `Wait`, `WaitForChild`, `InvokeServer`) moves the clock until it is
  answered, so a spec can call code that waits; a coroutine the code runs inside a stage
  thread (`coroutine.wrap`, as evaera's Promise does) is the stage's, so its waits yield it. A
  `require` never yields: a stage reads its tree's files up front, so a module that requires
  another lazily inside a stage thread or a coroutine finishes at once, as on Roblox. A stage
  thread that waits on Lune itself (an `@lune/fs` read) fails the stage call that ran it. Fake timers (`Playthrough.timers`,
  `jest.useFakeTimers`) move the clock of each stage the test made with their own: `advance(2)` is `stage:advance(2)`.
  The spec's own `task`, called in a stage thread (`stage.task.spawn(function() task.wait(10) end)`),
  is that stage's, real or fake timers alike: it waits on the stage's clock and counts in `stage:stats()`.
- **A short list of services**, each in its own file under
  [`packages/backstage/src/builtins`](../../packages/backstage/src/builtins) with what it
  keeps and what it does not claim: Players (join, leave, spawn, `PlayerAdded`, `LocalPlayer`,
  `PlayerGui`, `Kick`), RunService, remotes and bindables, HttpService's JSON and GUIDs,
  CollectionService's tags, TweenService (values eased frame by frame by `EasingStyle` and
  `EasingDirection`, with `DelayTime`, `Reverses` and `RepeatCount`; `GetValue`; `Completed`),
  Workspace's spatial queries and collision groups (below),
  DataStoreService (the in-memory stores integration specs get: versions, key info, listing),
  MessagingService, MemoryStoreService (hash maps, sorted maps, queues), whose calls yield a stage
  thread to the next resumption point before they answer, as Roblox's always yield (code that
  starts a save in a thread and then connects to hear it does hear it; on the spec's own thread
  they answer at once), MarketplaceService's
  receipts and `BindToClose`, and TextBox focus: `CaptureFocus`, `ReleaseFocus(submitted?)`,
  `IsFocused`, `Focused`, `FocusLost(enterPressed, nil)` and UserInputService's
  `GetFocusedTextBox`, `TextBoxFocused` and `TextBoxFocusReleased`, one TextBox focused at a time
  per stage (nothing types or clicks: the spec calls these). The real ProfileStore runs on them.
  What a client's startup calls (TopbarPlus and the like) answers as a desktop does:
  GuiService's `GetGuiInset` (no inset: a stage has no top bar; stub it for one) and
  `IsTenFootInterface` (false); ContextActionService's `BindAction`, `BindActionAtPriority`,
  `UnbindAction` and `UnbindAllActions` bind nothing, as no key is ever pressed (a spy on
  `BindAction` holds the handler to call), and `GetButton` is nil (no touch buttons);
  TeleportService's `GetLocalPlayerTeleportData` and `GetArrivingTeleportGui` are nil,
  `SetTeleportGui` is quiet, and `SetTeleportSetting` keeps what `GetTeleportSetting` reads
  (nothing teleports: stub `TeleportAsync`). A Sound's `Play`, `Pause`, `Resume` and `Stop` set
  `Playing`, `IsPlaying` and `IsPaused` (`Stop` also puts `TimePosition` back to 0) and fire
  `Played`, `Paused`, `Resumed` and `Stopped` with its `SoundId`; there is no audio, so
  `TimePosition` stands still and `Ended` fires only when the spec fires it.
- **Several servers and their clients.** Stages made with one `Playthrough.cloud()` share its
  clock, DataStores, MessagingService and MemoryStoreService, as the servers of one game do. A
  client stage made with `server = serverStage` joins that server as a player; its remotes fire
  the remote at the same path in the other stage at the next advance (a stage does not
  replicate, so each makes its own).
- **Spatial queries over the stage's parts.** `Raycast`, `Blockcast`, `Spherecast`,
  `GetPartBoundsInBox`, `GetPartBoundsInRadius` and `GetPartsInPart` on Workspace (and any
  WorldModel) look at the BaseParts under it, with `RaycastParams` and `OverlapParams` filters:
  `FilterType` and `FilterDescendantsInstances`, `CollisionGroup` (the groups registered with
  `RegisterCollisionGroup` and `CollisionGroupSetCollidable`, on Workspace or PhysicsService),
  `RespectCanCollide`, `MaxParts`, and a part with `CanCollide` and `CanQuery` off is never found.
  A cast does not report a part it starts inside, as on Roblox. Parts have Roblox's shapes: balls,
  cylinders (along X), wedges (`WedgePart` or `Shape` `Wedge`, rising to the back) and corner
  wedges, else the part's box (`CFrame` and `Size`). A cylinder against a box, wedge or cylinder is
  a 32-sided prism inside it (within half a percent; rays and balls meet the cylinder itself), and
  a `Blockcast`'s `Position` is the hit solid's point nearest the cast's center as it touches. A
  `MeshPart` or union is its box: all Roblox reads with `CollisionFidelity` `Box`; for the other
  fidelities the stage cannot read the mesh, so give the pieces Roblox would with
  `stage:collision(meshPart, { { CFrame = CFrame.new(0, -4.5, 0), Size = Vector3.new(10, 1, 10) },
  { CFrame = ..., Size = ..., Shape = Enum.PartType.Wedge } })` (each piece in the part's space). There is
  no simulation: parts are where the code, `stage:set` or `stage:physics` puts them. A query
  tests exactly only the parts whose box is near its own, so a big map stays fast (100 raycasts
  among 45 parts take about 0.08 s).
- **Terrain's voxels.** `workspace.Terrain` keeps Roblox's 4-stud cells, each a material and an
  occupancy: `FillBlock`, `FillBall`, `FillRegion`, `ReadVoxels` and `WriteVoxels` (regions on the
  grid, resolution 4; `ReadVoxels`' arrays are `[x][y][z]` with a `Size`). Casts hit terrain
  (`Instance` the Terrain, `Material` the cell's), water unless `IgnoreWater`, and pass through
  the terrain they start in. Approximate: a fill's occupancy is the share of each cell inside the
  shape (sampled 4 times along each side), and a cast meets a cell as a box from its floor up to
  its occupancy, so the top of a fill is where Roblox's smooth surface is and a partly filled
  cell's sides are on the grid. Overlap queries and touches do not see terrain; `FillCylinder`,
  `FillWedge` and `Clear` have no stand-in.
- **Pivots and network ownership.** `GetPivot` and `PivotTo` on parts (`CFrame * PivotOffset`)
  and models (the `PrimaryPart`'s pivot, else `WorldPivot`, else until that is set the center of
  the parts' bounding box), `PivotTo` moving every part inside by one offset. On the server,
  `GetNetworkOwner` is the player whose character holds the part, else nil (the server), until
  `SetNetworkOwner` or `SetNetworkOwnershipAuto`; `GetNetworkOwnershipAuto` and
  `CanSetNetworkOwnership` answer, and an anchored part or a client gets Roblox's error. Each part
  is its own: no assemblies, and no hand-over to a player who comes near.
- **Moves made by physics.** `stage:physics(part, { CFrame = ..., AssemblyLinearVelocity = ... })`
  moves a part as Roblox's physics does (a client's character replicating to the server, a part
  falling): `CFrame`, `Position`, `AssemblyLinearVelocity` and `AssemblyAngularVelocity` change
  and neither `Changed` nor `GetPropertyChangedSignal` fires, as Roblox documents for
  physics-driven changes; `Touched` and `TouchEnded` fire on both parts for contact that starts or
  ends (parts in Workspace, `CanTouch` on both, not both `Anchored`), which a script's write never
  fires. `stage:set` stays a script's write: change events, no touches.
- **What the code printed.** `print` and `warn` go to `stage:output()`, not the console.

## What it refuses

Any engine method with no stand-in errors when called:

```text
Humanoid:MoveTo has no stand-in in unit specs: stage:stub it, or test this at the integration level
```

What the engine refuses, it raises as Roblox does: a string with no script position in front,
so code that matches on a `pcall`'s message (`Nope is not a valid member of Part
"Workspace.Part"`, `Unable to create an Instance of type "Nope"`, `Unable to assign property
AbsoluteSize. Property is read only`) sees the same text. Where Lune itself refuses (a value of
the wrong type, a bad attribute name), the message is a string in Lune's words.

A property the engine owns and Lune has no value for (`Humanoid.Health`, `AbsoluteSize`,
`Player.UserId`) errors until the spec gives it one with `stage:set`; for instances the code makes
itself, set the class: `stage:set("GuiBase2d", "AbsoluteSize", Vector2.new(380, 120))`. A
property Roblox has and Lune's reflection database is too old to know (`TextChannelWindow`'s
`ShowAvatars` on Lune 0.10.5) takes code's writes and reads them back, with its change events;
read before any write, it errors until `stage:set` gives the instance or its class a value. A
class Lune cannot make at all (`UIBlur`) errors at `Instance.new`, saying so: mock the module
that makes it, or test it at the integration level. A stage has no physics
simulation, rendering, replication, pathfinding, audio or web services: stub what your module calls, or test
it at the integration level.

## Pitfalls

- **In the spec, an instance is a table.** The stage's code holds stand-ins whose `typeof` is
  `"Instance"`, but the spec runs in Lune, where `typeof(stage.Instance.new("Part"))` is
  `"table"`. Ask the stage: `stage.typeof(value)` answers as the stage's code does (`"Instance"`,
  `"RBXScriptSignal"`, `"EnumItem"`...); or keep the instances you made or found in your own
  variables rather than sorting values by type.
- **An instance is not a list.** `instance[1]` errors (`1 is not a valid member of Part`), as on
  Roblox: read children with `GetChildren()` or `FindFirstChild`, never by index. Helpers that
  tell a list from an instance with `instance[1] ~= nil` or `#instance` need `stage.typeof` instead.
- **A stub's mock keeps what it was called with.** Its `mock.calls` hold the instances it got, as
  any mock's calls do (`toHaveBeenCalledWith(player)` reads them), so a player passed to a stub is
  not freed while the mock lives. A soak that checks that players are freed calls the stub's
  `mockClear()` first. (Held weakly, a call's arguments would vanish whenever the collector ran,
  and `toHaveBeenCalledWith` would pass or fail from one run to the next.)
- **Adding keys while iterating can visit different keys than on Roblox.** Luau leaves
  `for k in next, t do t[other] = ... end` undefined when the loop adds keys, and its answer
  depends on whether the code runs in a safe environment. Roblox runs scripts in one; Lune runs a
  module with its own globals outside one, so such a loop can visit a different set of keys in a
  unit spec. Collect the new keys in a second table and add them after the loop.

## The API

| Call | Does |
| ---- | ---- |
| `Playthrough.backstage(options?)` | A new stage. `side`: `"server"` (default) or `"client"`; `userId`: the client's player; `signals`: `"immediate"` or `"deferred"`; `cloud`: a `Playthrough.cloud()` to share; `server`: the server stage a client stage joins; `plugin = true`: code gets Studio's `plugin` global (below); `frameRate`: its own cloud's frames a second (below); `now`: the moment its own cloud's clock starts at (below). |
| `Playthrough.cloud(options?)` | What several stages share: one clock (advancing any stage runs every stage's frames), DataStores, MessagingService, MemoryStoreService. `frameRate`: its stages' frames a second, 60 by default (below). `now`: the moment its clock starts at, a `DateTime` or a Unix time in seconds; the real time by default. |
| `stage.game`, `stage.Instance` | The stage's `game` and `Instance.new`. |
| `stage.player` | The client's own player (client side only). |
| `stage:require(path)` | A project file run in this stage, with `script` and `game` from its tree; instrumented with `--coverage`. It sees the globals the spec stubbed with `Playthrough.stubGlobal` before it loaded, over the stage's own. |
| `stage:mock(path, value?)`, `stage:spy(path)` | Every later require of that file, or of `"@lune/<name>"`, in this stage gets `value`, or a copy of the real module whose functions are mocks returning nil (`spy`: calling the real ones); a module that returns a function, one such mock function. A ModuleScript of the stage in place of `path` (with a `value`) stands in for a module the code makes at run time, which has no file. Returns what requires get ([Mocking](mocking.md)). |
| `stage:stub(classOrInstance, method, fn?)` | Stands in for an engine method on one instance or every instance of a class. Returns a mock ([Mocks](../reference/api/expect.md#mocks)) whose calls start with the instance. Inside `fn`, the same method on the same instance is the built-in, not the stub again (on other instances, the stub), so an `fn` that acts and then lets the engine answer calls it. Without `fn`, a spy on the built-in. |
| `stage:fire(instance, event, ...)` | Fires an engine event: `Touched`, `Triggered`, `OnServerEvent`, `MoveToFinished`... A table reaches an engine event's handlers as it is (a copy if it holds EnumItems, which the stage's code gets as its own), and a remote's or a bindable's as a copy, as Roblox sends them. `stage:fire(signal, ...)` fires a signal the engine made: `CollectionService:GetInstanceAddedSignal(tag)`, `GetPropertyChangedSignal(name)`. |
| `stage:callback(instance, name)` | The function code assigned to a callback: `OnServerInvoke`, `OnInvoke`, `ProcessReceipt`... |
| `stage:set(instance, property, value)` | Sets a value the engine owns, firing its change events. Given a class name instead, every instance of the class reads the value while the engine gave it none, a member Lune does not know included (it then has a `GetPropertyChangedSignal` too). `stage:set(instance, { Size = ..., Position = ... })` sets several before deferred work runs, as one engine step. |
| `stage:listeners(signal)` | How many connections are connected to an engine signal now (`stage:listeners(part.Touched)`). Code gets no `signal:GetConnections()`, as on Roblox, where no script has it. |
| `stage:physics(part, values)` | Moves a part as physics does: `values` sets `CFrame`, `Position`, `AssemblyLinearVelocity`, `AssemblyAngularVelocity` with no change events; `Touched` and `TouchEnded` fire for contact it starts or ends. |
| `stage:collision(part, pieces?)` | The collision geometry Roblox would read from a mesh the stage cannot: pieces `{ CFrame?, Size, Shape? }` in the part's space (`Shape` an `Enum.PartType`, `Block` by default), or nil for the part's box. Ignored while its `CollisionFidelity` is `Box`. |
| `stage.UserSettings()` | The stage's `UserSettings()`, as its code calls it: `stage.UserSettings().GameSettings`. |
| `stage.Enum` | The Enum the stage's code sees: its EnumItems for a spec to pass straight to the stage's modules. |
| `stage.typeof(value)` | `typeof` as the stage's code sees it: `"Instance"` for a stage instance (a table in the spec's Lune), `"RBXScriptSignal"`, `"EnumItem"`, `"TweenInfo"`... |
| `stage.task` | The stage's `task` (`spawn`, `defer`, `delay`, `wait`, `cancel`), for a spec to run code in a stage thread as the engine would: `stage.task.spawn(Service.start)` runs a service's loop, which then waits on the stage's clock. `spawn` and `wait` end as a stage call does; `defer` and `delay` only queue. |
| `stage.plugin` | In a stage made with `plugin = true`, the Plugin your plugin's scripts see as `plugin`: `CreateToolbar` and its `CreateButton`, `CreateDockWidgetPluginGui` (and `Async`, with `DockWidgetPluginGuiInfo.new`) make instances inside it to find and `stage:fire` (`Click`, `Unloading`); `GetSetting` and `SetSetting` keep values for the stage; stub any other method (`OpenScript`). Plugin-only, so no integration contract checks it against Studio. |
| `stage:join(userId?)`, `stage:leave(player)`, `stage:spawn(player)` | Players come and go; `spawn` gives a character and returns it. A join fires `PlayerAdded`: under `Immediate` its handlers run inside `join`, under `Deferred` at the end of the join's step, after work deferred before it (both before `join` returns). A join copies StarterGui into the `PlayerGui` (and on a client StarterPlayerScripts into `PlayerScripts`); a spawn copies StarterCharacterScripts into the character and StarterPack into the `Backpack`, as Roblox does (scripts copied do not run). `leave` fires `PlayerRemoving`, then takes the player out of Players and destroys its character at once, as Roblox does: work a handler defers, and a deferred handler, find it gone. Code that takes a player out of Players (`player.Parent = nil`, `player:Destroy()`) leaves it the same way, `PlayerRemoving` firing once it is out. |
| `stage:advance(seconds, options?)` | Moves the clock on in frames (60 Hz unless `frameRate` says). `advance(0)` runs what is deferred. `{ frames = false }` runs no frames: the clock jumps from each `task.wait` and `task.delay` due to the next, in order, then to the end (below). |
| `stage:close()` | Every player leaves, `BindToClose` runs and the clock moves until it returns (30 seconds at most), then the stage's frames stop. A client stage closing leaves its server. |
| `stage:purchase(player, productId)` | `ProcessReceipt` runs with Roblox's receipt; returns its decision. Not granted, the receipt is offered again (same `PurchaseId`) when the player joins again. |
| `stage:dataStores()` | The cloud's DataStoreService, with `fail(method, message?, times?)`, `budget(requestType, n)` and `requests` ([Saves](../reference/api/remotes.md#saves)). |
| `stage:output()` | What the stage's code printed and warned, and errors the engine logged: `{ { kind, text } }`. |
| `stage:stats(mark?)` | `{ connections, threads, timers, instances, detached, requires, writes, writesBy, made }`: what is still live, for leak checks (`instances`: in the game; `detached`: what the code made, tweens too, that is out of the game and not destroyed, each with what is inside it, counted while Lune holds it, so one nothing refers to leaves the count when the collector frees it), and what the code did: `writes`, the properties it assigned (the same value counts; `stage:set` does not), `writesBy`, those writes by `"Class.Property"` (`writesBy["Frame.Visible"]`), and `made`, the instances it made with `Instance.new`, `Clone` or `TweenService:Create`, by class. `requires` lists each module the stage loaded, once, as it finished loading: its file from the project root, or a ModuleScript made at run time by its full name, so a spec can say what a boot required (`expect(stage:stats().requires).toContain("src/client/Boot.luau")`). Given an earlier `stats()` as `mark`, each count is the change since then and `writesBy`, `made` and `requires` list only what changed since. |

An error in code the stage runs (an event handler, a delayed thread) fails the stage call that
ran it, so it fails the test; a spec that expects it says so with
`expect(function() stage:advance(0) end).toThrow("...")`. It also fires that stage's
`ScriptContext.Error(message, stackTrace, script)` as Roblox does, scripts named by their full name
(`"ServerScriptService.Shop:3: no stock"`, `"ServerScriptService.Shop, line 3 - function buy\n"`)
and `script` the innermost script in the trace, so an error reporter runs on real errors. Only the
stage whose thread failed hears it, on a cloud of several; an error in an `Error` handler does not
fire it again.

A UI update's cost, from the counts:

```luau
local mark = stage:stats()
Shop.render(items)
local since = stage:stats(mark)
expect(since.writes).toBe(3)
expect(since.made).toEqual({}) -- pooled: no new instances
```

### A chosen date: `now`

A stage's clock starts at the real time. For code that depends on the date (a weekly reset, an
event calendar), start it at a moment of your choosing: `os.time`, `os.date`, `tick`,
`DateTime.now` and `workspace:GetServerTimeNow()` all read from there, and move with `advance`.

```luau
local stage = Playthrough.backstage({ now = 1798761540 }) -- 2026-12-31T23:59:00Z
-- a DateTime works too (one from a stage's code), and Playthrough.cloud({ now = ... }) for several stages
```

### Long simulations: `frameRate` and `frames = false`

A stage runs 60 frames a simulated second, so hours of game time cost minutes of real time.
`Playthrough.backstage({ frameRate = 10 })`, or `Playthrough.cloud({ frameRate = 10 })` for
several stages, runs fewer, longer frames, as a server running at that rate would: `Heartbeat`
and `Stepped` fire 10 times a second with `dt = 0.1`, and `task.wait`, `task.delay` and a
signal's `Wait` still resume in time order, at the first frame due. The trade-off is timing:
every wait lasts at least one frame, and a wait shorter than a frame resumes late, at the frame,
with the time that really passed (`task.wait(0.05)` returns `0.1`). Code that counts frames
rather than reading `dt` sees fewer of them. Keep 60 Hz for specs about timing; take a lower
rate for a soak or an economy run over thousands of seconds.

```lua
local stage = Playthrough.backstage({ frameRate = 1 })
stage:require("src/server/Economy.luau").start()
stage:advance(24 * 3600) -- a simulated day in 86,400 frames, not 5,184,000
```

Code that only waits (a payout loop on `task.wait(60)`, a daily reset on `task.delay`) needs no
frames at all: `stage:advance(24 * 3600, { frames = false })` jumps the clock from each wait or
delay due to the next and runs them in order, so a day of an idle stage takes as long as its
timers do. Nothing that runs on frames moves meanwhile: `Heartbeat`, `Stepped` and the other
RunService events do not fire, tweens stand still, and each wait still lasts at least one frame's
time (a `task.wait()` loop wakes every 1/60 s of the clock, so it costs as many wakes as frames).

## Examples

A lamp a `ProximityPrompt` toggles, which turns itself off 10 seconds later
([`fixtures/backstage`](../../fixtures/backstage/src/server/Lamp.luau)):

```luau
prompt.Triggered:Connect(function(player: Player)
	part:SetAttribute("On", not part:GetAttribute("On"))
	part:SetAttribute("By", player.UserId)
end)
part:GetAttributeChangedSignal("On"):Connect(function()
	task.delay(10, function()
		part:SetAttribute("On", false)
	end)
end)
```

Only the engine fires `Triggered`, so the spec does, and moves the clock:

```luau
test("a prompt turns the lamp on for 10 seconds", function()
	local stage = Playthrough.backstage()
	local lamp = stage:require("src/server/Lamp.luau").build()
	local player = stage:join(42)

	stage:fire(lamp:FindFirstChildOfClass("ProximityPrompt"), "Triggered", player)
	expect(lamp:GetAttribute("On")).toBe(true)
	expect(lamp:GetAttribute("By")).toBe(42)

	stage:advance(10)
	expect(lamp:GetAttribute("On")).toBe(false)
end)
```

A client controller, its sibling modules mocked, an engine method stubbed and a size the engine
would measure set by hand:

```luau
local stage = Playthrough.backstage({ side = "client" })
local play, playFn = Playthrough.jest.fn()
stage:mock("src/client/Controllers/SoundController.luau", { play = playFn })
stage:stub("GuiService", "GetGuiInset", function()
	return Vector2.zero, Vector2.zero
end)
local Effects = stage:require("src/client/Controllers/EffectsController.luau")

local layer = stage.Instance.new("Frame")
stage:set(layer, "AbsoluteSize", Vector2.new(800, 600))
layer.Parent = stage.player.PlayerGui
```

`stage:stub` and `stage:spy` take engine methods and files. A datatype's constructor
(`RaycastParams.new`, `OverlapParams.new`, `TweenInfo.new`) is a global, so stub it with
`Playthrough.stubGlobal` before the stage requires the module; a mock that calls the real
constructor counts the calls and keeps the queries working:

```luau
local made = Playthrough.jest.fn(RaycastParams.new)
Playthrough.stubGlobal("RaycastParams", { new = made })
local Aim = Playthrough.backstage():require("src/shared/Aim.luau")
Aim.down(Vector3.new(0, 10, 0))
expect(made).toHaveBeenCalledTimes(1)
```

## Held to the real engine

Each promise above is a contract spec in
[`fixtures/demo/tests/shared/contracts`](../../fixtures/demo/tests/shared/contracts), written
against `{ game, Instance, advance }`. Playthrough's own unit run holds a stage to them
([`tests/backstage/contracts.spec.luau`](../../tests/backstage/contracts.spec.luau)); the demo's
integration run holds Studio to the same checks, with Roblox's `game`, `Instance` and `task.wait`.

The events, methods, callbacks, read-only properties and the properties newer than Lune each
class has come from Roblox's API dump: `lune run api` regenerates
`packages/backstage/src/api.luau` from the Studio build of the day (`lune run api --
version-...` from a given build).
