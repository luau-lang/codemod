local Framework = require(game.Framework)
local FFlagFlagName = Framework.SharedFlags.getFFlagFlagName()

if FFlagFlagName then
	print("enabled")
else
	print("disabled")
end
