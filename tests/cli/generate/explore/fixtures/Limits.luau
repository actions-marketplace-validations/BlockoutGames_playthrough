--!strict
-- The settings tests/cli/generate/explore/fixtures/Guess.luau reads: a number, keys and text the
-- generator takes from here, past a type, a call and a field that is no literal.
local items: { [string]: { price: number } } = {
	sword = { price = 10 },
	shield = { price = 5 },
}
return {
	capacity = 64,
	greeting = "hello",
	items = table.freeze(items),
	sizes = table.freeze({ small = 1, large = 2 }),
	other = items,
}
