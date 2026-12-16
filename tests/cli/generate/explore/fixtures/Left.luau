local Left = {}

function Left.check(code: string, count: number): string
	if code == string.reverse("olleh") then
		return "hello"
	elseif count > 10 then
		return "many"
	end
	-- selene: allow(unused_variable)
	local function never()
		return not code
	end
	local size = if count > 5 then "big" else "small"
	return (code ~= "" and code or "none") .. size
end

function Left.unused(value: number): boolean
	return value > 1
end

-- stylua: ignore
function Left.either(a: boolean, b: boolean): boolean
	return a
		or b
end

function Left.range(m: number): boolean
	return m < 1 or m > 12 or m == 7
end

function Left.all(a: boolean, b: boolean, c: boolean): boolean
	return a and b and c
end

return Left
