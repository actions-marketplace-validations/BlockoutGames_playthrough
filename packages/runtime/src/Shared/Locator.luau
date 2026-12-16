--!strict
-- A locator describes elements on one player's screen as a list of steps, searched from their
-- PlayerGui, never a reference to them. Building one sends nothing; each action, read or
-- assertion is a command the owning client carries out, waiting for the element first.
-- Pure: the owner does the sending, so the server uses this and Lune tests it.

local Locator = {}
Locator.__index = Locator

-- One narrowing step. The client's Query module resolves them, in order, from PlayerGui.
export type Step = {
	kind: "css" | "text" | "testId" | "role" | "name" | "nth" | "filter",
	selector: string?,
	text: string?,
	exact: boolean?,
	pattern: boolean?,
	id: string?,
	role: string?,
	name: string?,
	index: number?,
	hasText: string?,
	hasNotText: string?,
	visible: boolean?,
}

-- What a locator needs from the client handle that owns it.
export type Owner = {
	_send: (self: any, name: string, args: { [string]: any }, timeout: number?) -> any,
	_actionTimeout: (self: any) -> number,
}

export type TextOptions = { exact: boolean?, pattern: boolean? }
export type ActionOptions = { timeout: number? }
export type ClickOptions =
	{ timeout: number?, button: ("left" | "right" | "middle")?, count: number?, offset: Vector2? }

export type Locator = typeof(setmetatable(
	{} :: { kind: "PlaythroughLocator", _owner: Owner, _steps: { Step } },
	Locator
))

function Locator.new(owner: Owner, steps: { Step }): Locator
	return setmetatable(
		{ kind = "PlaythroughLocator" :: "PlaythroughLocator", _owner = owner, _steps = steps },
		Locator
	)
end

local function extend(self: Locator, step: Step): Locator
	local steps = table.clone(self._steps)
	table.insert(steps, step)
	return Locator.new(self._owner, steps)
end

-- Narrowing. Each search runs inside what the locator matched so far.

-- Roblox's selector syntax (Instance:QueryDescendants): "TextButton#Buy", ".Tag", "[$Attr = 1]",
-- "Frame > TextLabel", ":has(...)".
function Locator.locator(self: Locator, selector: string): Locator
	return extend(self, { kind = "css", selector = selector })
end

-- A text element whose text contains `text` (case-insensitive), equals it (`exact`), or matches
-- a Luau pattern (`pattern`).
function Locator.getByText(self: Locator, text: string, options: TextOptions?): Locator
	return extend(
		self,
		{ kind = "text", text = text, exact = options and options.exact, pattern = options and options.pattern }
	)
end

-- An element with the TestId attribute set to `id`.
function Locator.getByTestId(self: Locator, id: string): Locator
	return extend(self, { kind = "testId", id = id })
end

-- An element of a kind ("button", "textbox", "text", "image", "list", "frame", "video",
-- "viewport"), optionally by the text it shows.
function Locator.getByRole(self: Locator, role: string, options: (TextOptions & { name: string? })?): Locator
	return extend(self, {
		kind = "role",
		role = role,
		name = options and options.name,
		exact = options and options.exact,
		pattern = options and options.pattern,
	})
end

-- An element by its Instance.Name.
function Locator.getByName(self: Locator, name: string): Locator
	return extend(self, { kind = "name", name = name })
end

-- The element at a 1-based position among the matches; negative counts from the end.
function Locator.nth(self: Locator, index: number): Locator
	assert(index ~= 0 and index % 1 == 0, "nth(index) takes a whole number: 1 for the first, -1 for the last")
	return extend(self, { kind = "nth", index = if index > 0 then index - 1 else index })
end

function Locator.first(self: Locator): Locator
	return self:nth(1)
end

function Locator.last(self: Locator): Locator
	return self:nth(-1)
end

-- Keeps the matches that contain a text, lack one, or are (or are not) visible.
function Locator.filter(self: Locator, options: { hasText: string?, hasNotText: string?, visible: boolean? }): Locator
	return extend(
		self,
		{ kind = "filter", hasText = options.hasText, hasNotText = options.hasNotText, visible = options.visible }
	)
end

-- Actions: each waits until the element is attached, visible, stable, enabled and not covered.

local function act(self: Locator, action: string, params: { [string]: any }, options: ActionOptions?)
	local timeout = (options and options.timeout) or self._owner:_actionTimeout()
	return self._owner:_send(
		"action",
		{ steps = self._steps, action = action, params = params, timeout = timeout },
		timeout
	)
end

function Locator.click(self: Locator, options: ClickOptions?)
	act(self, "click", {
		button = options and options.button,
		count = options and options.count,
		offset = options and options.offset,
	}, options)
end

function Locator.dblclick(self: Locator, options: ActionOptions?)
	act(self, "click", { count = 2 }, options)
end

function Locator.rightClick(self: Locator, options: ActionOptions?)
	act(self, "click", { button = "right" }, options)
end

function Locator.hover(self: Locator, options: ActionOptions?)
	act(self, "hover", {}, options)
end

-- Replaces a TextBox's text as a player would: click it, select all, delete, type.
-- `submit` presses Return afterwards (FocusLost fires with enterPressed).
function Locator.fill(self: Locator, text: string, options: (ActionOptions & { submit: boolean? })?)
	act(self, "fill", { text = text, submit = options and options.submit }, options)
end

function Locator.clear(self: Locator, options: ActionOptions?)
	act(self, "fill", { text = "" }, options)
end

-- Types at the cursor, after focusing a TextBox that is not focused.
function Locator.type(self: Locator, text: string, options: ActionOptions?)
	act(self, "type", { text = text }, options)
end

-- Presses a key or chord ("Return", "Shift+E"), focusing a TextBox first.
function Locator.press(self: Locator, key: string, options: ActionOptions?)
	act(self, "press", { key = key }, options)
end

function Locator.focus(self: Locator, options: ActionOptions?)
	act(self, "focus", {}, options)
end

function Locator.scrollIntoView(self: Locator, options: ActionOptions?)
	act(self, "scrollIntoView", {}, options)
end

-- Scrolls the mouse wheel over the element (positive scrolls up).
function Locator.wheel(self: Locator, delta: number, options: ActionOptions?)
	act(self, "wheel", { delta = delta }, options)
end

-- Waits for the element to be "visible" (default), "hidden", "attached" or "detached".
function Locator.waitFor(self: Locator, options: { state: string?, timeout: number? }?)
	local timeout = (options and options.timeout) or self._owner:_actionTimeout()
	self._owner:_send("waitFor", { steps = self._steps, state = options and options.state, timeout = timeout }, timeout)
end

-- Reads, answered at once without waiting.

local function query(self: Locator, name: string, params: { [string]: any }?): any
	return self._owner:_send("query", { steps = self._steps, query = name, params = params })
end

function Locator.count(self: Locator): number
	return query(self, "count")
end

function Locator.isVisible(self: Locator): boolean
	return query(self, "isVisible")
end

function Locator.isEnabled(self: Locator): boolean
	return query(self, "isEnabled")
end

function Locator.textContent(self: Locator): string
	return query(self, "textContent")
end

function Locator.allTextContents(self: Locator): { string }
	return query(self, "allTexts")
end

function Locator.getAttribute(self: Locator, name: string): any
	return query(self, "getAttribute", { name = name })
end

function Locator.getProperty(self: Locator, name: string): any
	return query(self, "getProperty", { name = name })
end

function Locator.boundingBox(self: Locator): { x: number, y: number, width: number, height: number }?
	return query(self, "boundingBox")
end

-- One locator per current match, for looping over a list.
function Locator.all(self: Locator): { Locator }
	local list = {}
	for index = 1, self:count() do
		table.insert(list, self:nth(index))
	end
	return list
end

-- Used by expect(locator): runs a matcher on the client until it passes or times out.
function Locator._assert(
	self: Locator,
	matcher: string,
	args: { any },
	negate: boolean
): { pass: boolean, message: string? }
	local timeout = self._owner:_actionTimeout()
	-- A plain array: a packed table's `n` would make it a mixed table, which remotes refuse.
	local count = (args :: any).n or #args
	local list = table.move(args, 1, count, 1, {})
	local last = list[count]
	if type(last) == "table" and last.timeout ~= nil then
		timeout = last.timeout
		-- toBeAccessible's options share the table with the timeout: keep the rest.
		local rest = table.clone(last)
		rest.timeout = nil
		list[count] = if next(rest) ~= nil then rest else nil
	end
	args = list
	return self._owner:_send(
		"assert",
		{ steps = self._steps, matcher = matcher, args = args, negate = negate, timeout = timeout },
		timeout
	)
end

-- Used by expect(locator).toMatchScreenSnapshot: waits on the client until the element's outline
-- is `saved` (any outline when nil) and answers { pass, message, value = the outline }.
function Locator._screenSnapshot(
	self: Locator,
	saved: string?,
	timeout: number?
): { pass: boolean, message: string?, value: string? }
	local wait = timeout or self._owner:_actionTimeout()
	return self._owner:_send("screenSnapshot", {
		steps = self._steps,
		matcher = "toMatchScreenSnapshot",
		args = { saved },
		negate = false,
		timeout = wait,
	}, wait)
end

-- A one-line description of steps for messages: getByTestId("shop") >> getByText("Buy").
function Locator.describe(steps: { Step }): string
	local parts = {}
	for _, step in steps do
		local kind = step.kind
		if kind == "css" then
			table.insert(parts, `locator({string.format("%q", step.selector :: string)})`)
		elseif kind == "text" then
			table.insert(parts, `getByText({string.format("%q", step.text :: string)})`)
		elseif kind == "testId" then
			table.insert(parts, `getByTestId({string.format("%q", step.id :: string)})`)
		elseif kind == "role" then
			local name = if step.name then `, \{ name = {string.format("%q", step.name)} }` else ""
			table.insert(parts, `getByRole({string.format("%q", step.role :: string)}{name})`)
		elseif kind == "name" then
			table.insert(parts, `getByName({string.format("%q", step.name :: string)})`)
		elseif kind == "nth" then
			local index = step.index :: number
			table.insert(parts, `nth({if index >= 0 then index + 1 else index})`)
		elseif kind == "filter" then
			table.insert(parts, "filter(...)")
		end
	end
	return if #parts == 0 then "the screen" else table.concat(parts, " >> ")
end

-- Locators are recognised by this field (a spec may hold a copy of the runtime of its own).
function Locator.isLocator(value: any): boolean
	return type(value) == "table" and rawget(value, "kind") == "PlaythroughLocator"
end

return Locator
