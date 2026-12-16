# Remotes and saves

Remote events a test can read and fire, exploit testing, and the in-memory DataStores.

## Remote events

Playthrough records every `RemoteEvent` and `UnreliableRemoteEvent` in the game: on the server,
what each client sent; on each client, what the server sent it. A test sees only the events of
its own run. Each event is a table:

| Field    | Is                                                                  |
| -------- | ------------------------------------------------------------------- |
| `remote` | The remote's `Name`.                                                |
| `path`   | Its full name: `"ReplicatedStorage.Remotes.Buy"`.                   |
| `client` | On `session:remoteEvents`, the number of the client that sent it.   |
| `args`   | The arguments, as they arrived.                                     |
| `at`     | Seconds since the test started.                                     |

A remote is named by its `Name`, or by its full path when two share a name.

[Remo](https://github.com/littensy/remo)'s names work as they are: `fireServer("shop.buy", ...)`,
`invokeServer("shop.getItems")`, `waitForRemoteEvent("shop.buy")`. Remo makes one remote for each
it declares, named with its whole dotted name (`shop.buy` for `buy` in the `shop` namespace), all
in one `Configuration` called `container` inside the Remo package; a `.returns()` remote is a
`RemoteFunction`, an `.unreliable()` one an `UnreliableRemoteEvent`. That is Remo's layout as of
its `main` branch; another library that names its remotes the same way works too.

```luau
test("a purchase sends one request, and the server refuses a forged price", function(session)
	local alice = session:client(1)
	alice:getByRole("button", { name = "Buy sword" }):click()
	expect(session:waitForRemoteEvent("Buy").args[1]).toBe("sword")

	-- Play a modified client: fire the remote with arguments the interface never sends.
	alice:fireServer("Buy", "sword", { price = 0 })
	expect(alice:invokeServer("GetCoins")).toBe(100)
end)
```

Roblox hands events fired before anything listens to the first listener, so recording starts
once the players are in (the game's scripts have connected by then), and a remote created later
is watched from a second after it appears. Remote functions are not recorded. Set
`recordRemotes = false` for a spec that measures network traffic itself.

### Exploit testing

`client:fuzzServer(remote, options?)` fires a `RemoteEvent` from that client with hostile
arguments, as an exploiter would, and fails the test when a fire makes the server log an error
or changes what must not change. It returns `{ fired, skipped, findings }`.

The hostile values: `nil`, booleans, `0`, `-1`, `0.5`, `-1e9`, `2^53`, `1e308`, `±math.huge`,
NaN, empty, huge and odd strings, empty, array, dictionary and 40-deep tables, `Vector3`s of NaN
and of `1e9`, and every other player and their character. The list is fixed, so a finding
repeats on every run.

| Option      | Is                                                                                       |
| ----------- | ---------------------------------------------------------------------------------------- |
| `args`      | A valid call, as the interface sends it (`{ "sword", 1 }`). Each argument in turn takes each hostile value. Without it, each value is sent alone. |
| `unchanged` | A function whose result no fire may change, compared before and after each one. By default, the firing player's `leaderstats` values and attributes. `false` checks errors only. |
| `settle`    | Seconds the server gets to act on a fire once it arrives (default `0.1`).               |

```luau
test("the shop refuses whatever a modified client sends", function(session)
	local alice = session:client(1)
	alice:fuzzServer("Buy", { args = { "sword", 1 } })
	alice:fuzzServer("Gift", {
		unchanged = function()
			return session:client(2).player.leaderstats.Coins.Value -- nor may the other player gain
		end,
	})
end)
```

A failure names each fire and what it broke:

```text
Collect trusts a modified client: 21 of 21 fires broke something
  no arguments: changed Coins = 0 → Coins = 1
  nil: changed Coins = 1 → Coins = 2
```

A value Roblox will not carry (too deep, too large) is skipped, not reported. A stat the game
changes on its own, such as time played, needs `unchanged` set to what the remote may not touch.

## Saves

The test place is a local file, so Roblox's DataStores are not available to it. Playthrough
gives each session an in-memory DataStoreService instead, which a spec can seed so its players
start from a given save. Nothing in it reaches your live keys, and it is gone when the session
ends. The game uses it only in a test build, where `ReplicatedStorage.Playthrough` exists:

```luau
local testing = ReplicatedStorage:FindFirstChild("Playthrough")
local DataStoreService = if testing
	then require(testing:WaitForChild("DataStores")) :: any
	else game:GetService("DataStoreService")
local saves = DataStoreService:GetDataStore("PlayerData")
```

The spec gives the saves by store name and key. In a Studio test, player `n` is `Player{n}`
with `UserId` `-n`:

```luau
return Playthrough.spec({
	clients = 2,
	dataStores = { PlayerData = { ["Player_-1"] = { coins = 500 } } },
}, function()
	test("a returning player keeps their coins", function(session)
		local alice = session:client(1)
		expect(alice:getByTestId("coins")).toHaveText("Coins: 500")
		alice:getByTestId("collect"):click()
		expect.poll(function()
			return (session:dataStore("PlayerData"):GetAsync("Player_-1"))
		end).toEqual({ coins = 501 })
	end)
end)
```

Stores have `GetAsync`, `SetAsync`, `UpdateAsync`, `RemoveAsync` and `IncrementAsync`, each with
Roblox's key info (version, times, user ids, metadata); a value DataStores would refuse (an
Instance, a function) fails the same way. Every write is a version (`GetVersionAsync`,
`ListVersionsAsync`), and `ListKeysAsync` and `ListDataStoresAsync` list in pages. The service's
`fail(method, message?, times?)` makes calls fail (`"*"`: every method), `budget(requestType, n)`
sets what `GetRequestBudgetForRequestType` answers (100 otherwise) and `requests` counts calls by
method. A spec file's saves carry over from test to test, as they
would live; each spec file starts again from its `dataStores`. For ProfileStore, see
[Packages](../../guide/packages.md#profilestore-and-datastores).

### Ordered stores

`GetOrderedDataStore(name, scope?)` gives a store for leaderboards: the same five methods, with
integer values only (anything else fails, naming the key), and
`GetSortedAsync(ascending, pageSize, minValue?, maxValue?)`. It returns Roblox's pages: `IsFinished`,
`GetCurrentPage()` (a list of `{ key = ..., value = ... }`) and `AdvanceToNextPageAsync()` (an
error on the last page). `pageSize` is 1 to 100; `minValue` and `maxValue` are integers, both
inclusive. Equal values come in key order (Roblox does not say how it orders them).

An ordered store is seeded from `dataStores` like any other, and reads and writes the same data
as the plain store of its name: Roblox keeps the two apart, so do not give a plain store and an
ordered one the same name in a test.

```luau
return Playthrough.spec({ dataStores = { Wins = { ["-1"] = 12, ["-2"] = 30 } } }, function()
	test("the leaderboard shows the top player", function(session)
		local wins = Playthrough.dataStores():GetOrderedDataStore("Wins")
		expect(wins:GetSortedAsync(false, 10):GetCurrentPage()[1]).toEqual({ key = "-2", value = 30 })
		expect(session:client(1):getByTestId("leader")).toHaveText("Player2: 30")
	end)
end)
```
