-- Keep the climate in each player's lighting (heat and humidity of the biome
-- they are in) so that clients can draw climate dependent weather effects
-- such as morning mist. Rendering only.

if not core.settings:get_bool("enable_climate_lighting", true) then
	return
end

local INTERVAL = 3
local timer = 0

core.register_globalstep(function(dtime)
	timer = timer + dtime
	if timer < INTERVAL then
		return
	end
	timer = 0
	for _, player in ipairs(core.get_connected_players()) do
		local data = core.get_biome_data(player:get_pos())
		if data and data.heat and data.humidity then
			local w = player:get_lighting().weather or {}
			if math.abs((w.heat or 50) - data.heat) > 1 or
					math.abs((w.humidity or 50) - data.humidity) > 1 then
				player:set_lighting({weather = {heat = data.heat, humidity = data.humidity}})
			end
		end
	end
end)
