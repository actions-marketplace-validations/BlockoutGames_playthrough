# Assertions

`expect` and its matchers, retried locator checks, snapshots, accessibility, perf budgets and leak checks.

## `expect`

### Values, checked once

`toBe(value)`, `toEqual(table)` (deep, names the first difference), `toBeTruthy()`,
`toBeFalsy()`, `toBeNil()`, `toBeGreaterThan(n)`, `toBeGreaterThanOrEqual(n)`,
`toBeLessThan(n)`, `toBeLessThanOrEqual(n)`, `toBeCloseTo(n, places?)`, `toContain(item)`
(a table item or a substring), `toHaveLength(n)`, `toMatch(pattern)` (a Luau pattern),
`toThrow(part?)`, `toBeDefined()`, `toBeNan()`, `toMatchObject(subset)` (the keys `subset`
names, deeply; others allowed), `toContainEqual(item)`, `toHaveProperty(path, value?)` (a path
such as `"a.b"` or `{ "a", "b" }`). Jest's names work too: `toStrictEqual`, `toBeUndefined`,
`toThrowError`.

### Mocks

`Playthrough.jest.fn(implementation?)` returns a callable mock and a plain function that
records into it (for APIs that refuse a callable table); `Playthrough.jest.spyOn(table, key)`
replaces a function with a mock that calls the original. A mock has `mock.calls`,
`mock.results`, `mockReturnValue`, `mockReturnValueOnce`, `mockImplementation`,
`mockImplementationOnce`, `mockClear`, `mockReset` and `mockRestore`. Each call in
`mock.calls` has its argument count as `n`, so `table.unpack(call, 1, call.n)` keeps trailing
nils; equality ignores it.

`toHaveBeenCalled()`, `toHaveBeenCalledTimes(n)`, `toHaveBeenCalledWith(...)`,
`toHaveBeenLastCalledWith(...)`, `toHaveBeenNthCalledWith(n, ...)` check what a mock recorded.
`toHaveBeenCalledBefore(other)` compares two mocks' first calls, and `toHaveNoOtherCalls()` passes
when every call of a mock (or of each mock in a table) was matched by a call matcher that passed.
`mockName(name)` names a mock in messages.

`Playthrough.mock`, `Playthrough.spy`, `Playthrough.when`, `Playthrough.strict` and
`Playthrough.mocked` mock whole tables and modules, stub by argument and make strict mocks
([Mocking](../../guide/mocking.md)). Every mock a test makes or changes goes back as it was when
the test ends.

```luau
local mock, onBuy = Playthrough.jest.fn()
Shop.buy("sword", onBuy)
expect(mock).toHaveBeenCalledWith("sword", expect.any("number"))
```

### Asymmetric matchers

Values that stand for many inside `toEqual`, `toMatchObject` and the call matchers:
`expect.anything()` (not nil), `expect.any("number")` (by `type` or `typeof`),
`expect.stringContaining(text)`, `expect.stringMatching(pattern)`,
`expect.objectContaining(subset)`, `expect.arrayContaining(items)`.

`expect.extend({ toBeEven = function(self, received) return { pass = ..., message = function()
return "..." end } end })` adds a matcher, Jest's way.

### Locators, retried until they pass

Each takes an optional last `{ timeout = seconds }` (default: the spec's `actionTimeout`).

`toBeVisible()`, `toBeHidden()`, `toBeEnabled()`, `toBeDisabled()`, `toBeFocused()`,
`toHaveText(text)` (the whole text, whitespace collapsed), `toContainText(text)`,
`toHaveCount(n)`, `toHaveAttribute(name, value)`, `toHaveProperty(name, value)`,
`toBeAccessible(options?)` ([Accessibility](#accessibility)),
`toMatchScreenSnapshot(name?)` ([Screen snapshots](#screen-snapshots)).

### Inverting, polling and soft

`expect(x).never.toBe(y)` inverts any matcher. `expect.poll(read, { timeout?, interval? })`
calls `read()` until the matcher passes, for server-side values that change soon.

`expect.soft(x)` takes the same matchers, locator ones included, but a failure does not stop the
test: it is recorded, the test goes on, and at its end the test fails with every soft failure
(then the hard one, if any). Use it to check many things about one screen in one run.

```luau
expect.soft(player:getByTestId("coins")).toHaveText("Coins: 0")
expect.soft(player:getByTestId("level")).toHaveText("Level 1")
expect.soft(player.player:GetAttribute("Tutorial")).toBe(true)
```

Matchers are called with a dot: `expect(x).toBe(1)`. A colon also works.

### Snapshots

`expect(value).toMatchSnapshot(hint?)` compares a value with the one saved the first time the
test ran. A spec's snapshots live beside it, in `__snapshots__/<spec>.snap.luau`
(`tests/__snapshots__/Shop.spec.snap.luau` for `tests/Shop.spec.luau`). The file is a module that
returns a table. Each key is the test's full name and a count within the test, as in Jest
(`"shop › lists the items 1"`; with a hint, `"shop › lists the items: price 2"`), and each value
is readable text:

```luau
return {
	["shop › lists the items 1"] = [[
{
	coins = 5,
	items = {
		"sword",
	},
}]],
}
```

Keys are sorted, strings quoted and tables indented; a table inside itself shows as `<cycle>`,
an engine value with its type (`Vector3(1, 2, 3)`), a function as `<function>`. Commit the files
and review their changes as you would code.

- A new snapshot is written when the run ends. In CI (the `CI` environment variable is set) it
  fails instead: run the spec on your machine and commit the file.
- A value that changed fails the test with the lines that differ, `- ` in the snapshot and `+ `
  received. `--update-snapshots` accepts the new values and removes the snapshots of tests that
  are gone.
- The run ends with a line such as `  2 snapshots written, 1 updated`.
- They work in `playthrough test` and `playthrough run`. The Studio plugin does not save them yet.

### Screen snapshots

`expect(locator).toMatchScreenSnapshot(name?)` keeps the element's outline, the text the trace
shows for a screen, in the spec's snapshot file, and compares it on every later run, with the
same rules as `toMatchSnapshot` (written the first time, refused in CI, `--update-snapshots`, a
diff on failure). `name` tells two snapshots in one test apart; a last `{ timeout = seconds }`
works as for other locator matchers. The element must be the only match and visible; the client
waits for its outline to be the saved one before it gives up and shows the diff.

```luau
test("the shop lists what is for sale", function(session)
	local shop = session:client(1):getByTestId("shop")
	expect(shop).toMatchScreenSnapshot()
end)
```

```text
- TextLabel "Coins: 120" #Coins [TestId=shop.coins]
- TextButton "Sword 50" #Sword
- TextButton "Shield 30" #Shield (disabled)
```

The outline has no positions or sizes, so it is the same at every screen size. Each line is an
element that means something (text, a button, a text box, an image, a test id) with its class,
its text, `#Name`, its test id and `(disabled)`; frames without meaning are left out, and hidden
elements too. So that it is the same on every run, siblings are sorted by `LayoutOrder`, then
name, class and text (not by the order the game made them), and GUIDs (`HttpService:GenerateGUID`)
in names and texts read `<guid>`. Text that changes on its own (a timer) changes the snapshot:
snapshot a part of the screen without it.

### Accessibility

`expect(locator).toBeAccessible(options?)` checks the element and everything shown inside it, and
lists every issue with the element's path:

```text
client 1: expect(getByTestId("shop")).toBeAccessible(): after 5s, got 2 issues:
  - Shop > Panel > Hint: text contrast 2.32:1 is under 4.5:1 (#AAAAAA on #FFFFFF)
  - Shop > Panel > Close: touch target 30x20 px is under 44x44 px
```

| Check | Fails when | Option (default) |
| ----- | ---------- | ---------------- |
| Text contrast | The ratio of the text's colour to what is behind it (WCAG 2) is under the threshold. Behind it is its own background and its ancestors', blended down to the nearest opaque one; text over an image or the 3D world is not judged. | `contrast` (`4.5`); `largeContrast` (`3`) for text of 24 px, or 19 px bold |
| Text size | The size text shows at is under the minimum: `TextSize`, or for `TextScaled` the height the engine fitted it to (`TextBounds`). | `minTextSize` (`12`) |
| Cut off text | `TextFits` is false: cut off with `TextTruncate`, or spilling out of its box. | |
| Touch targets | A button (`GuiButton`) is narrower or shorter than the minimum. | `minTouchTarget` (`44`) |

Hidden elements are skipped: `Visible = false` on them or above them, a disabled `ScreenGui`, no
size, or fully transparent text. The element itself must be visible. Options and the timeout
share one table: `toBeAccessible({ minTextSize = 14, timeout = 2 })`; a threshold of `0` turns
its check off. `.never` passes while there is an issue.

Not checked: the colours of images and gradients, rich-text font sizes, `UIScale` (sizes are as
the element sets them), and the lines a wrapped `TextScaled` text takes (it is judged as one line,
so it can read larger than it shows).

## Perf budgets

`expect(fn).toFinishWithin(seconds)` calls `fn` and fails when it took longer, waits included,
at every level, unit specs too:

```luau
expect(function()
	Inventory.sort(bigInventory)
end).toFinishWithin(0.05)
```

A spec's `budgets` option is checked on every client through each test of an end-to-end spec:

```luau
return Playthrough.spec({ budgets = { frameTime = 33, memory = 50, dataSent = 20 } }, function()
	test("opening the shop stays smooth", function(session) ... end)
end)
```

| Budget | Measured on each client from the test's start to its end |
| ------ | --------------------------------------------------------- |
| `frameTime` | Milliseconds: the 95th percentile of the frames' times (`RunService.Heartbeat`), so one hitch does not fail a test; the message also gives the slowest frame and when. |
| `memory` | Megabytes the client's memory (`Stats:GetTotalMemoryUsageMb()`) grew by at its peak. Growth, not the total: a Studio test client's total includes Studio itself. |
| `dataSent` | The highest rate the client sent data at, as `Stats.DataSendKbps` reports it (KB/s). |

A breach fails the test (or adds to its failure) with the value, the client and when:

```text
over budget:
  client 2: frame time 41.2 ms (95th percentile of 180 frames) is over the budget of 33 ms; the slowest frame took 96.4 ms, 1.3s into the test
```

Only the clients in the session when the test starts are measured. Integration and unit specs
take the option and ignore it: they have no clients. Studio runs every client on one machine with
the editor, so set frame-time budgets from what a run on your machine (or CI's) shows, not from a
phone's.

### Leaks

`session:expectNoLeaks(action, options?)` runs `action` twice to warm up, counts the instances on
the server and on every client, runs it `rounds` more times and counts again. A side whose
instances grew by at least one per round fails the test, with the groups that grew most:

```luau
test("the shop does not leak", function(session)
	local player = session:client(1)
	session:expectNoLeaks(function()
		player:getByRole("button", { name = "Shop" }):click()
		player:getByTestId("close-shop"):click()
	end)
end)
```

```text
leak: instances kept growing
  client 1: 10 more instances after 10 rounds
    Players.Player1.PlayerGui.Shop.List › Frame +10
```

| Option   | Is                                                                                 |
| -------- | ---------------------------------------------------------------------------------- |
| `rounds` | Times the action runs between the two counts (default 10).                         |
| `warmup` | Times it runs before the first count, so caches and first-time setup are not counted (default 2). |
| `settle` | Seconds to wait before each count, for `Debris` and fades to finish (default 1).   |

Instances are counted, not memory: a script cannot force a garbage collection, so memory moves
with the collector, while an instance left behind stays. A leak that holds only Lua tables or
connections is not seen. Integration specs have no clients, so only the server is counted.
