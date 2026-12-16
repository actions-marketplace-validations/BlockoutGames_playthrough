--!strict
-- A save's versions, newest first, as ProfileStore's VersionQuery (lm-loleris/profilestore 1.0.3)
-- reads them: it refuses a sort direction that is not one of Enum.SortDirection's, then lists.
local DataStoreService = game:GetService("DataStoreService")

local Versions = {}

function Versions.query(store: string, key: string, direction: Enum.SortDirection?): { string }
	if direction ~= nil and (typeof(direction) ~= "EnumItem" or direction.EnumType ~= Enum.SortDirection) then
		error(`Invalid sort_direction ({tostring(direction)})`)
	end
	local found = {}
	for _, info in DataStoreService:GetDataStore(store):ListVersionsAsync(key, direction):GetCurrentPage() do
		table.insert(found, info.Version)
	end
	return found
end

function Versions.newest(store: string, key: string): { string }
	return Versions.query(store, key, Enum.SortDirection.Descending)
end

return Versions
