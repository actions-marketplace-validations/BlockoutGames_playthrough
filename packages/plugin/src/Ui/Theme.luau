--!strict
-- The panel's colours, fonts and sizes in one place. Colours come from Studio's theme: paint()
-- remembers which colour each property shows, so follow() can repaint them all when the theme changes.

local Types = require("../Model/Types")

local Theme = {}

export type Role = Types.Tone | "background" | "button" | "input" | "card" | "accent"

-- Studio's colour for each role, with a dark-theme fallback for when Studio's theme can't be read.
local STUDIO: { [string]: { name: string, fallback: Color3 } } = {
	background = { name = "MainBackground", fallback = Color3.fromRGB(46, 46, 46) },
	text = { name = "MainText", fallback = Color3.fromRGB(230, 230, 230) },
	muted = { name = "DimmedText", fallback = Color3.fromRGB(150, 150, 150) },
	button = { name = "Button", fallback = Color3.fromRGB(60, 60, 60) },
	input = { name = "InputFieldBackground", fallback = Color3.fromRGB(37, 37, 37) },
	card = { name = "Item", fallback = Color3.fromRGB(53, 53, 53) },
}
-- Status colours read the same on light and dark themes.
local FIXED: { [string]: Color3 } = {
	good = Color3.fromRGB(46, 160, 67),
	bad = Color3.fromRGB(218, 54, 51),
	flaky = Color3.fromRGB(210, 153, 34),
	accent = Color3.fromRGB(53, 132, 228),
}

Theme.font = {
	body = Enum.Font.SourceSans,
	strong = Enum.Font.SourceSansSemibold,
	bold = Enum.Font.SourceSansBold,
}
Theme.textSize = { body = 15, small = 14 }
Theme.size = { control = 24, row = 22, gap = 6, margin = 8 }

local function read(): { [string]: Color3 }
	local palette = table.clone(FIXED)
	for role, entry in STUDIO do
		local ok, color = pcall(function()
			return (settings() :: any).Studio.Theme:GetColor((Enum.StudioStyleGuideColor :: any)[entry.name])
		end)
		palette[role] = if ok then color else entry.fallback
	end
	return palette
end

local palette = read()
-- Weak keys: a destroyed instance drops out once nothing else holds it.
local painted: { [Instance]: { [string]: Role } } = setmetatable({}, { __mode = "k" }) :: any

-- Sets `property` to the role's colour now and after every theme change.
function Theme.paint(instance: Instance, property: string, role: Role)
	local roles = painted[instance]
	if not roles then
		roles = {}
		painted[instance] = roles
	end
	roles[property] = role;
	(instance :: any)[property] = palette[role]
end

-- Repaints everything when Studio's theme changes; disconnect it when the plugin unloads.
function Theme.follow(): RBXScriptConnection?
	local ok, connection = pcall(function()
		return (settings() :: any).Studio.ThemeChanged:Connect(function()
			palette = read()
			for instance, roles in painted do
				for property, role in roles do
					(instance :: any)[property] = palette[role]
				end
			end
		end)
	end)
	return if ok then connection else nil
end

return Theme
