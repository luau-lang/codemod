local function strict(t)
	return t
end

local standard = {
	SharedFlags = require(script.SharedFlags),
}

return strict(standard) :: typeof(standard)
