--!strict
-- Finds where every statement of a Luau file starts, including those inside functions, for the
-- coverage instrumenter. It parses enough of Luau to know where statements begin and end:
-- expressions, function bodies, tables, if-expressions, compound assignment, `continue`, and type
-- annotations, casts and declarations. Types are stepped over and never counted (they do not
-- run), nor is code inside a `type function` (it runs while the code is checked).
--
-- The test generator (generate/inspect.luau) reads modules with it too: each statement's depth
-- (0 at the file's top, 1 inside one function), and each function's parameters, their type
-- annotations and its return type, as written.

local lexer = require("./lexer")

local statements = {}

export type Statement = { start: number, line: number, depth: number }
-- A parameter: its name ("..." for varargs) and its type annotation's text, if any.
export type Param = { name: string, type: string? }
-- A function: its name (or "<anonymous>"), the line it is written on, and where its body starts;
-- `at` is where it is written (its `function` keyword, or its declaration), `finish` one past
-- its `end`, `depth` the number of functions around it, `returns` its return type's text and
-- `returnsValue` whether one of its own `return` statements has a value.
export type Function = {
	name: string,
	line: number,
	start: number,
	at: number,
	finish: number,
	depth: number,
	params: { Param },
	returns: string?,
	returnsValue: boolean,
}
-- One way through a branch (lcov's BRDA); `block` numbers the branch point.
--   An `if` statement: `arm` is 0 for `then`, then each `elseif`, then `else`. An `if` without
--   `else` gets an implicit arm at its `end`, so "never false" shows. These count at `start`.
--   An if-expression: an arm per result, `wrap = "value"` from `start` to `finish`.
--   `and` / `or`: arm 0 is the right side running (`wrap = "value"`), arm 1 the left side
--   deciding alone (`wrap = "falsy"` for `and`, `"truthy"` for `or`, around the left side).
export type Wrap = "value" | "falsy" | "truthy"
export type Branch = {
	line: number,
	block: number,
	arm: number,
	start: number,
	implicit: boolean,
	finish: number?, -- one past the expression's last character, for a wrapped arm
	wrap: Wrap?,
}

type Token = lexer.Token

local BINARY = {
	["+"] = true,
	["-"] = true,
	["*"] = true,
	["/"] = true,
	["//"] = true,
	["%"] = true,
	["^"] = true,
	[".."] = true,
	["=="] = true,
	["~="] = true,
	["<"] = true,
	["<="] = true,
	[">"] = true,
	[">="] = true,
	["and"] = true,
	["or"] = true,
}

local COMPOUND = {
	["+="] = true,
	["-="] = true,
	["*="] = true,
	["/="] = true,
	["//="] = true,
	["%="] = true,
	["^="] = true,
	["..="] = true,
}

-- Each binary operator's left and right priority, as Lua's parser has them: `..` and `^` bind to
-- the right. A unary operator binds at 12.
local PRIORITY: { [string]: { number } } = {
	["or"] = { 1, 1 },
	["and"] = { 2, 2 },
	["=="] = { 3, 3 },
	["~="] = { 3, 3 },
	["<"] = { 3, 3 },
	["<="] = { 3, 3 },
	[">"] = { 3, 3 },
	[">="] = { 3, 3 },
	[".."] = { 9, 8 },
	["+"] = { 10, 10 },
	["-"] = { 10, 10 },
	["*"] = { 11, 11 },
	["/"] = { 11, 11 },
	["//"] = { 11, 11 },
	["%"] = { 11, 11 },
	["^"] = { 14, 13 },
}
local UNARY = 12

local BLOCK_END = { ["end"] = true, ["else"] = true, ["elseif"] = true, ["until"] = true }

local OPENERS = { ["("] = ")", ["{"] = "}", ["["] = "]", ["<"] = ">" }

-- Returns the statements of `source` in the order they appear, its functions in the order their
-- bodies start, and the arms of its `if` statements.
function statements.find(source: string): ({ Statement }, { Function }, { Branch })
	local tokens = lexer.tokenize(source)
	local position = 1
	local found: { Statement } = {}
	local functions: { Function } = {}
	local branches: { Branch } = {}
	local blocks = 0
	local counting = true
	local lastEnd = 1 -- one past the last character of the token most recently consumed
	local enclosing: { Function } = {} -- the functions around the current token, innermost last

	local function peek(offset: number?): Token
		return tokens[math.min(position + (offset or 0), #tokens)]
	end

	-- Whether the token at `offset` is this keyword or symbol (or a name spelled so).
	local function is(value: string, offset: number?): boolean
		local token = peek(offset)
		return token.kind ~= "string" and token.kind ~= "eof" and token.value == value
	end

	local function advance(): Token
		local token = tokens[position]
		if position < #tokens then
			position += 1
		end
		if token.kind ~= "eof" then
			lastEnd = token.start + #token.value
		end
		return token
	end

	-- A wrapped arm of a branch point inside an expression.
	local function wrapped(line: number, block: number, arm: number, start: number, finish: number, wrap: Wrap)
		if counting then
			table.insert(
				branches,
				{ line = line, block = block, arm = arm, start = start, implicit = false, finish = finish, wrap = wrap }
			)
		end
	end

	local function fail(expected: string): never
		local token = peek()
		local shown = if token.kind == "eof" then "the end of the file" else string.format("%q", token.value)
		error(`line {token.line}: expected {expected}, found {shown}`, 0)
	end

	local function expect(value: string)
		if not is(value) then
			fail(string.format("%q", value))
		end
		advance()
	end

	local function name(): Token
		if peek().kind ~= "name" then
			fail("a name")
		end
		return advance()
	end

	-- Skips a bracketed run of tokens: (...), {...}, [...], <...>, nesting included.
	local function skipBalanced()
		local open = advance().value
		local stack = { OPENERS[open] }
		while #stack > 0 do
			local token = advance()
			if token.kind == "eof" then
				fail(string.format("%q", stack[#stack]))
			elseif token.kind == "symbol" then
				local closer = OPENERS[token.value]
				if closer then
					table.insert(stack, closer)
				elseif token.value == stack[#stack] then
					table.remove(stack)
				end
			end
		end
	end

	-- Types are read only to step over them.
	local parseType: () -> ()

	local function typeAtom()
		local token = peek()
		if is("(") or is("{") then
			skipBalanced()
		elseif is("<") then
			skipBalanced() -- a generic function type: <T>(T) -> T
			typeAtom()
		elseif is("...") or is("|") or is("&") then
			-- A variadic type, or a leading separator: `type T = | "a" | "b"`.
			advance()
			typeAtom()
		elseif token.kind == "name" and token.value == "typeof" and is("(", 1) then
			advance()
			skipBalanced()
		elseif token.kind == "string" or is("nil") or is("true") or is("false") then
			advance()
		elseif token.kind == "name" then
			advance()
			while is(".") do
				advance()
				name()
			end
			if is("<") then
				skipBalanced()
			end
			if is("...") then
				advance() -- a generic pack: T...
			end
		else
			fail("a type")
		end
	end

	function parseType()
		typeAtom()
		while true do
			if is("?") then
				advance()
			elseif is("|") or is("&") or is("->") then
				advance()
				typeAtom()
			else
				return
			end
		end
	end

	local expression: () -> ()
	local block: () -> ()

	local function expressionList()
		expression()
		while is(",") do
			advance()
			expression()
		end
	end

	-- A type annotation, stepped over; returns its text.
	local function typeText(): string
		local first = peek().start
		parseType()
		return string.sub(source, first, lastEnd - 1)
	end

	local function functionBody(label: string, line: number, at: number)
		if is("<") then
			skipBalanced()
		end
		expect("(")
		local params: { Param } = {}
		while not is(")") do
			local param: Param = { name = if is("...") then advance().value else name().value }
			if is(":") then
				advance()
				param.type = typeText()
			end
			table.insert(params, param)
			if is(",") then
				advance()
			elseif not is(")") then
				fail('"," or ")"')
			end
		end
		advance()
		local returns = nil
		if is(":") then
			advance()
			returns = typeText()
		end
		local record: Function = {
			name = label,
			line = line,
			start = peek().start,
			at = at,
			finish = 0,
			depth = #enclosing,
			params = params,
			returns = returns,
			returnsValue = false,
		}
		if counting then
			table.insert(functions, record)
		end
		table.insert(enclosing, record)
		block()
		table.remove(enclosing)
		expect("end")
		record.finish = lastEnd
	end

	local function tableConstructor()
		expect("{")
		while not is("}") do
			if is("[") then
				advance()
				expression()
				expect("]")
				expect("=")
				expression()
			elseif peek().kind == "name" and is("=", 1) then
				advance()
				advance()
				expression()
			else
				expression()
			end
			if is(",") or is(";") then
				advance()
			elseif not is("}") then
				fail('"," or "}"')
			end
		end
		advance()
	end

	local function attributes()
		while is("@") do
			advance()
			if is("[") then
				skipBalanced() -- @[attribute(arguments)]
			else
				name()
			end
		end
	end

	-- Called only where isArguments said so.
	local function arguments()
		if is("(") then
			advance()
			if not is(")") then
				expressionList()
			end
			expect(")")
		elseif is("{") then
			tableConstructor()
		else
			advance() -- a string
		end
	end

	local function isArguments(offset: number): boolean
		return is("(", offset) or is("{", offset) or peek(offset).kind == "string"
	end

	local function suffixed()
		if is("(") then
			advance()
			expression()
			expect(")")
		else
			name()
		end
		while true do
			if is(".") then
				advance()
				name()
			elseif is("[") then
				advance()
				expression()
				expect("]")
			elseif is(":") and peek(1).kind == "name" and isArguments(2) then
				advance()
				advance()
				arguments()
			elseif isArguments(0) then
				arguments()
			else
				return
			end
		end
	end

	local function simple()
		local token = peek()
		if token.kind == "number" or token.kind == "string" or is("nil") or is("true") or is("false") or is("...") then
			advance()
		elseif is("{") then
			tableConstructor()
		elseif is("@") then
			attributes()
			local keyword = peek()
			expect("function")
			functionBody("<anonymous>", keyword.line, keyword.start)
		elseif is("function") then
			local keyword = advance()
			functionBody("<anonymous>", keyword.line, keyword.start)
		elseif is("if") then
			local keyword = advance()
			blocks += 1
			local id, arms = blocks, 0
			local function result()
				local start = peek().start
				expression()
				wrapped(keyword.line, id, arms, start, lastEnd, "value")
				arms += 1
			end
			expression()
			expect("then")
			result()
			while is("elseif") do
				advance()
				expression()
				expect("then")
				result()
			end
			expect("else")
			result()
		else
			suffixed()
		end
	end

	-- An expression whose operators all bind tighter than `limit`, by precedence climbing, so the
	-- two sides of each `and` and `or` are known exactly.
	local function subexpression(limit: number)
		local start = peek().start
		if is("not") or is("-") or is("#") then
			advance()
			subexpression(UNARY)
		else
			simple()
			while is("::") do
				advance()
				parseType()
			end
		end
		while peek().kind ~= "string" and BINARY[peek().value] and PRIORITY[peek().value][1] > limit do
			local leftEnd = lastEnd
			local operator = advance()
			local rightStart = peek().start
			subexpression(PRIORITY[operator.value][2])
			if operator.value == "and" or operator.value == "or" then
				blocks += 1
				wrapped(operator.line, blocks, 0, rightStart, lastEnd, "value")
				wrapped(operator.line, blocks, 1, start, leftEnd, if operator.value == "and" then "falsy" else "truthy")
			end
		end
	end

	function expression()
		subexpression(0)
	end

	local function bindings()
		repeat
			if is(",") then
				advance()
			end
			name()
			if is(":") then
				advance()
				parseType()
			end
		until not is(",")
	end

	local function typeDeclaration()
		-- A type declaration is gone once the code is compiled: nothing there to run or count.
		if counting then
			table.remove(found)
		end
		if is("function") then
			-- A type function runs while types are checked; its statements are not the program's.
			advance()
			local named = name()
			local was = counting
			counting = false
			functionBody(named.value, named.line, named.start)
			counting = was
			return
		end
		name()
		if is("<") then
			skipBalanced()
		end
		expect("=")
		parseType()
	end

	-- Whether `continue` at the current token is the statement, not a variable named so.
	local function isContinue(): boolean
		if not (peek().kind == "name" and peek().value == "continue") then
			return false
		end
		local next = peek(1)
		return not (
			isArguments(1)
			or is(".", 1)
			or is("[", 1)
			or is("=", 1)
			or is(",", 1)
			or is(":", 1)
			or (next.kind == "symbol" and COMPOUND[next.value] ~= nil)
		)
	end

	local function assignmentOrCall()
		suffixed()
		if is("=") or is(",") then
			while is(",") do
				advance()
				suffixed()
			end
			expect("=")
			expressionList()
		elseif peek().kind == "symbol" and COMPOUND[peek().value] then
			advance()
			expression()
		end
	end

	local function statement()
		local token = peek()
		if is("@") then
			-- Attributes belong to the function declaration that follows: one statement.
			attributes()
			statement()
			return
		end
		if counting then
			table.insert(found, { start = token.start, line = token.line, depth = #enclosing })
		end
		local value = token.value
		if token.kind == "name" and value == "export" and is("type", 1) then
			advance()
			advance()
			typeDeclaration()
		elseif token.kind == "name" and value == "type" and (peek(1).kind == "name" or is("function", 1)) then
			advance()
			typeDeclaration()
		elseif isContinue() or value == "break" then
			advance()
		elseif token.kind == "name" or is("(") then
			assignmentOrCall()
		elseif value == "local" then
			advance()
			if is("function") then
				advance()
				local named = name()
				functionBody(named.value, named.line, token.start)
			else
				bindings()
				if is("=") then
					advance()
					expressionList()
				end
			end
		elseif value == "function" then
			advance()
			local parts = { name().value }
			while is(".") do
				advance()
				table.insert(parts, "." .. name().value)
			end
			if is(":") then
				advance()
				table.insert(parts, ":" .. name().value)
			end
			functionBody(table.concat(parts), token.line, token.start)
		elseif value == "if" then
			blocks += 1
			local id, arms = blocks, 0
			local function arm(implicit: boolean)
				if counting then
					table.insert(
						branches,
						{ line = token.line, block = id, arm = arms, start = peek().start, implicit = implicit }
					)
				end
				arms += 1
			end
			advance()
			expression()
			expect("then")
			arm(false)
			block()
			while is("elseif") do
				advance()
				expression()
				expect("then")
				arm(false)
				block()
			end
			if is("else") then
				advance()
				arm(false)
				block()
			else
				arm(true)
			end
			expect("end")
		elseif value == "while" then
			advance()
			expression()
			expect("do")
			block()
			expect("end")
		elseif value == "do" then
			advance()
			block()
			expect("end")
		elseif value == "for" then
			advance()
			bindings()
			if is("=") then
				advance()
			else
				expect("in")
			end
			expressionList()
			expect("do")
			block()
			expect("end")
		elseif value == "repeat" then
			advance()
			block()
			expect("until")
			expression()
		elseif value == "return" then
			advance()
			local next = peek()
			local ends = next.kind == "eof" or (next.kind == "keyword" and BLOCK_END[next.value]) or is(";")
			if not ends then
				if #enclosing > 0 then
					enclosing[#enclosing].returnsValue = true
				end
				expressionList()
			end
		else
			fail("a statement")
		end
	end

	function block()
		while true do
			while is(";") do
				advance()
			end
			local token = peek()
			if token.kind == "eof" or (token.kind == "keyword" and BLOCK_END[token.value]) then
				return
			end
			statement()
		end
	end

	block()
	if peek().kind ~= "eof" then
		fail("the end of the file")
	end
	return found, functions, branches
end

return statements
