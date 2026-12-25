-- Luanti
-- Copyright (C) 2014 sapier
-- SPDX-License-Identifier: LGPL-2.1-or-later

local function table_to_flags(ftable)
	-- Convert e.g. { jungles = true, caves = false } to "jungles,nocaves"
	local str = {}
	for flag, is_set in pairs(ftable) do
		str[#str + 1] = is_set and flag or ("no" .. flag)
	end
	return table.concat(str, ",")
end

-- Same as check_flag but returns a string
local function strflag(flags, flag)
	return (flags[flag] == true) and "true" or "false"
end

local cb_caverns = { "caverns", fgettext("Caverns"),
	fgettext("Very large caverns deep in the underground") }

local flag_checkboxes = {
	v5 = {
		cb_caverns,
	},
	v7 = {
		cb_caverns,
		{ "ridges", fgettext("Rivers"), fgettext("Sea level rivers") },
		{ "mountains", fgettext("Mountains") },
		{ "floatlands", fgettext("Floatlands (experimental)"),
		fgettext("Floating landmasses in the sky") },
	},
	carpathian = {
		cb_caverns,
		{ "rivers", fgettext("Rivers"), fgettext("Sea level rivers") },
	},
	valleys = {
		{ "altitude_chill", fgettext("Altitude chill"),
		fgettext("Reduces heat with altitude") },
		{ "altitude_dry", fgettext("Altitude dry"),
		fgettext("Reduces humidity with altitude") },
		{ "humid_rivers", fgettext("Humid rivers"),
		fgettext("Increases humidity around rivers") },
		{ "vary_river_depth", fgettext("Vary river depth"),
		fgettext("Low humidity and high heat causes shallow or dry rivers") },
	},
	flat = {
		cb_caverns,
		{ "hills", fgettext("Hills") },
		{ "lakes", fgettext("Lakes") },
	},
	fractal = {
		{ "terrain", fgettext("Additional terrain"),
		fgettext("Generate non-fractal terrain: Oceans and underground") },
	},
	v6 = {
		{ "trees", fgettext("Trees and jungle grass") },
		{ "flat", fgettext("Flat terrain") },
		{ "mudflow", fgettext("Mud flow"), fgettext("Terrain surface erosion") },
		{ "temples", fgettext("Desert temples"),
		fgettext("Different dungeon variant generated in desert biomes (only if dungeons enabled)") },
		-- Biome settings are in mgv6_biomes below
	},
}

local mgv6_biomes = {
	{
		fgettext("Temperate, Desert, Jungle, Tundra, Taiga"),
		{jungles = true, snowbiomes = true}
	},
	{
		fgettext("Temperate, Desert, Jungle"),
		{jungles = true, snowbiomes = false}
	},
	{
		fgettext("Temperate, Desert"),
		{jungles = false, snowbiomes = false}
	},
}


local mapgen_desc = {
	v7 = fgettext_ne("Mountains, floatlands"),
	valleys = fgettext_ne("Deep river valleys"),
	carpathian = fgettext_ne("Rugged highlands"),
	v5 = fgettext_ne("Caves and cliffs"),
	flat = fgettext_ne("Perfectly level"),
	fractal = fgettext_ne("Fractal shapes"),
	v6 = fgettext_ne("Classic terrain"),
	singlenode = fgettext_ne("Empty world"),
}

-- "lantern" layout: a centered dialog card over the dimmed menu.
local function create_world_formspec_lantern(dialogdata, game, mapgens, current_mg, flags,
		disallowed_mapgen_settings)
	local C = lantern.colors
	local W, H, px = lantern.get_screen()
	local function dp(v) return lantern.dp(v, px) end
	local lh = lantern.line_height(px, 0.5)
	local bh, fh = dp(34), dp(34)
	dialogdata.mg = current_mg

	-- Features (switches) for the right column
	local feats = {}
	if current_mg ~= "singlenode" and not disallowed_mapgen_settings["mg_flags"] then
		feats[#feats + 1] = { "main", "caves", fgettext("Caves"), fgettext("Network of tunnels and caves") }
		feats[#feats + 1] = { "main", "dungeons", fgettext("Dungeons") }
		feats[#feats + 1] = { "main", "decorations", fgettext("Decorations"),
			fgettext("Structures appearing on the terrain, typically trees and plants") }
	end
	if flag_checkboxes[current_mg] and not disallowed_mapgen_settings["mg" .. current_mg .. "_spflags"] then
		for _, tab in ipairs(flag_checkboxes[current_mg]) do
			feats[#feats + 1] = { current_mg, tab[1], tab[2], tab[3] }
		end
		if current_mg == "v6" then
			feats[#feats + 1] = { "v6", "biomeblend", fgettext("Biome blending"),
				fgettext("Smooth transition between biomes") }
		end
	end

	local DW = math.min(W - 1, dp(880))
	local RW = dp(290)
	local cols = 4
	local chip_h = dp(58)
	local rows = math.ceil(#mapgens / cols)
	local body_h = math.max(
		(lh * 1.3 + fh + dp(16)) * 2 + lh * 1.3 + rows * (chip_h + dp(8)) + (game.id == "devtest" and dp(70) or 0),
		lh * 1.6 + #feats * dp(38) + (current_mg == "v6" and dp(70) or 0) + dp(24))
	local header_h, footer_h = dp(66), dp(66)
	local DH = header_h + dp(24) + body_h + dp(16) + footer_h
	local x0, y0 = (W - DW) / 2, math.max(0.2, (H - DH) / 2)

	local fs = {
		("formspec_version[6]size[%f,%f,false]padding[0,0]position[0.5,0.5]anchor[0.5,0.5]"):format(W, H),
		"bgcolor[#070A10B0;true]",
		lantern.panel(x0, y0, DW, DH),
		("box[%f,%f;%f,%f;#FFFFFF12]box[%f,%f;%f,%f;#FFFFFF12]"):format(x0, y0 + header_h, DW, dp(1),
			x0, y0 + DH - footer_h, DW, dp(1)),
		lantern.heading(x0 + dp(26), y0 + header_h / 2, fgettext("Create a world"), 1.35),
		lantern.button_style("world_create_cancel_x", "nav"),
		("button[%f,%f;%f,%f;world_create_cancel_x;×]"):format(x0 + DW - dp(26) - dp(30), y0 + (header_h - dp(30)) / 2,
			dp(30), dp(30)),
	}
	local function add(...)
		for i = 1, select("#", ...) do
			fs[#fs + 1] = select(i, ...)
		end
	end
	local function small(x, y, text)
		add(("style_type[label;font_size=*0.85;textcolor=%s]label[%f,%f;%s]style_type[label;font_size=;textcolor=]"):format(
				C.dim, x, y, text))
	end
	local function input(name, x, y, w, value)
		add(("box[%f,%f;%f,%f;#0E131DFF]image[%f,%f;%f,%f;%s;8]"):format(x, y, w, fh, x, y, w, fh,
				lantern.tex("lantern_glass.png")),
			("style[%s;border=false;textcolor=%s]"):format(name, C.text),
			("field[%f,%f;%f,%f;%s;;%s]"):format(x + dp(8), y, w - dp(16), fh, name, core.formspec_escape(value or "")))
	end

	-- Left column
	local lx = x0 + dp(26)
	local lw = DW - dp(52) - RW - dp(26)
	local y = y0 + header_h + dp(24)
	small(lx, y + lh * 0.4, fgettext("World name"))
	y = y + lh * 1.1
	input("te_world_name", lx, y, lw, dialogdata.worldname)
	add("set_focus[te_world_name;false]")
	y = y + fh + dp(16)
	local half = (lw - dp(12)) / 2
	small(lx, y + lh * 0.4, fgettext("Game"))
	if not disallowed_mapgen_settings["seed"] then
		small(lx + half + dp(12), y + lh * 0.4, fgettext("Seed"))
	end
	y = y + lh * 1.1
	add(("box[%f,%f;%f,%f;#141A26FF]"):format(lx, y, half, fh),
		("label[%f,%f;%s]"):format(lx + dp(12), y + fh / 2, core.formspec_escape(game.title or game.id)))
	if not disallowed_mapgen_settings["seed"] then
		input("te_seed", lx + half + dp(12), y, half, dialogdata.seed)
		if (dialogdata.seed or "") == "" then
			add(("style_type[label;textcolor=%s]label[%f,%f;%s]style_type[label;textcolor=]"):format(C.dim,
					lx + half + dp(22), y + fh / 2, fgettext("Random")))
		end
	end
	y = y + fh + dp(16)
	small(lx, y + lh * 0.4, fgettext("Map generator"))
	y = y + lh * 1.1
	local cw = (lw - dp(8) * (cols - 1)) / cols
	for i, mg in ipairs(mapgens) do
		local cx = lx + ((i - 1) % cols) * (cw + dp(8))
		local cy = y + math.floor((i - 1) / cols) * (chip_h + dp(8))
		local sel = mg == current_mg
		local name = "mgchip_" .. mg
		add(lantern.button_style(name, sel and "nav_selected" or "secondary"),
			("button[%f,%f;%f,%f;%s;]"):format(cx, cy, cw, chip_h, name),
			("style_type[label;font=bold;textcolor=%s]label[%f,%f;%s]"):format(sel and C.amber_light or C.text,
				cx + dp(12), cy + chip_h * 0.33, core.formspec_escape(mg)),
			("style_type[label;font=;font_size=*0.75;textcolor=%s]label[%f,%f;%s]"):format(C.dim,
				cx + dp(12), cy + chip_h * 0.7, core.formspec_escape(mapgen_desc[mg] or "")),
			"style_type[label;font=;font_size=;textcolor=]")
	end
	y = y + rows * (chip_h + dp(8))

	if game.id == "devtest" then
		add(("box[%f,%f;%f,%f;#F2A54122]"):format(lx, y + dp(4), lw, dp(56)),
			("style_type[label;textcolor=%s]label[%f,%f;%s]style_type[label;textcolor=]"):format(C.amber_light,
				lx + dp(14), y + dp(32), fgettext("Development Test is meant for developers.")))
		local il = fgettext_ne("Install another game")
		local iw = lantern.text_width(il, px) + dp(32)
		add(lantern.button_style("world_create_open_cdb", "secondary"),
			("button[%f,%f;%f,%f;world_create_open_cdb;%s]"):format(lx + lw - iw - dp(11), y + dp(15), iw, bh,
				core.formspec_escape(il)))
	end

	-- Right column: features
	local rx = x0 + DW - dp(26) - RW
	local ry = y0 + header_h + dp(24)
	add(("box[%f,%f;%f,%f;#0E131DCC]"):format(rx, ry, RW, body_h))
	add(lantern.caption(rx + dp(16), ry + dp(20), fgettext("WORLD FEATURES")))
	local fy = ry + dp(40)
	for _, f in ipairs(feats) do
		local id = "flag_" .. f[1] .. "_" .. f[2]:gsub("_", "-")
		local on = flags[f[1]] and flags[f[1]][f[2]]
		local name = "tog" .. id
		add(("style[%s;border=false;bgimg=;bgcolor=#0000;halign=left;textcolor=%s;padding=0]"):format(name, C.text),
			("style[%s:hovered;bgcolor=#FFFFFF0C]"):format(name),
			("button[%f,%f;%f,%f;%s;%s]"):format(rx + dp(16), fy, RW - dp(32), dp(34), name, f[3]),
			("image[%f,%f;%f,%f;%s]"):format(rx + RW - dp(16) - dp(34), fy + dp(7), dp(34), dp(20),
				lantern.tex(on and "lantern_switch_on.png" or "lantern_switch_off.png")),
			("box[%f,%f;%f,%f;#FFFFFF0C]"):format(rx + dp(16), fy + dp(36), RW - dp(32), dp(1)))
		if f[4] then
			add(("tooltip[%s;%s]"):format(name, f[4]))
		end
		fy = fy + dp(38)
	end
	if current_mg == "v6" then
		local biometype = flags.v6.snowbiomes and 1 or (flags.v6.jungles and 2 or 3)
		local items = {}
		for b = 1, #mgv6_biomes do
			items[b] = mgv6_biomes[b][1]
		end
		small(rx + dp(16), fy + dp(14), fgettext("Biomes"))
		add(("dropdown[%f,%f;%f,%f;mgv6_biomes;%s;%d]"):format(rx + dp(16), fy + dp(28), RW - dp(32), fh,
				table.concat(items, ","), biometype))
	end

	-- Footer
	local fy2 = y0 + DH - footer_h + (footer_h - bh) / 2
	local cl, crl = fgettext_ne("Cancel"), fgettext_ne("Create")
	local crw = lantern.text_width(crl, px) + dp(48)
	local clw = lantern.text_width(cl, px) + dp(32)
	add(lantern.button_style("world_create_confirm", "primary", "font=bold"),
		("button[%f,%f;%f,%f;world_create_confirm;%s]"):format(x0 + DW - dp(26) - crw, fy2, crw, bh,
			core.formspec_escape(crl)),
		lantern.button_style("world_create_cancel", "secondary"),
		("button[%f,%f;%f,%f;world_create_cancel;%s]"):format(x0 + DW - dp(26) - crw - dp(10) - clw, fy2, clw, bh,
			core.formspec_escape(cl)))

	return table.concat(fs)
end

local function create_world_formspec(dialogdata)

	local current_mg = dialogdata.mg
	local mapgens = core.get_mapgen_names()

	local flags = dialogdata.flags

	local game = pkgmgr.find_by_gameid(core.settings:get("menu_last_game"))
	if game == nil then
		-- should never happen but just pick the first game
		game = pkgmgr.games[1]
		core.settings:set("menu_last_game", game.id)
	end

	local disallowed_mapgen_settings = {}
	if game ~= nil then
		local gameconfig = Settings(game.path.."/game.conf")

		current_mg = current_mg or gameconfig:get("default_mapgen") or core.settings:get("mg_name")

		local allowed_mapgens = (gameconfig:get("allowed_mapgens") or ""):split()
		for key, value in pairs(allowed_mapgens) do
			allowed_mapgens[key] = value:trim()
		end

		local disallowed_mapgens = (gameconfig:get("disallowed_mapgens") or ""):split()
		for key, value in pairs(disallowed_mapgens) do
			disallowed_mapgens[key] = value:trim()
		end

		if #allowed_mapgens > 0 then
			for i = #mapgens, 1, -1 do
				if table.indexof(allowed_mapgens, mapgens[i]) == -1 then
					table.remove(mapgens, i)
				end
			end
		end

		if #disallowed_mapgens > 0 then
			for i = #mapgens, 1, -1 do
				if table.indexof(disallowed_mapgens, mapgens[i]) > 0 then
					table.remove(mapgens, i)
				end
			end
		end

		local ds = (gameconfig:get("disallowed_mapgen_settings") or ""):split()
		for _, value in pairs(ds) do
			disallowed_mapgen_settings[value:trim()] = true
		end
	end

	local mglist = ""
	local selindex
	do -- build the list of mapgens
		local i = 1
		local first_mg
		for k, v in pairs(mapgens) do
			if not first_mg then
				first_mg = v
			end
			if current_mg == v then
				selindex = i
			end
			i = i + 1
			mglist = mglist .. core.formspec_escape(v) .. ","
		end
		if not selindex then
			selindex = 1
			current_mg = first_mg
		end
		mglist = mglist:sub(1, -2)
	end

	if lantern.enabled() then
		return create_world_formspec_lantern(dialogdata, game, mapgens, current_mg, flags,
				disallowed_mapgen_settings)
	end

	-- The logic of the flag element IDs is as follows:
	-- "flag_main_foo-bar-baz" controls dialogdata.flags["main"]["foo_bar_baz"]
	-- see the buttonhandler for the implementation of this

	local mg_main_flags = function(mapgen, y)
		if mapgen == "singlenode" then
			return "", y
		end
		if disallowed_mapgen_settings["mg_flags"] then
			return "", y
		end

		local form = "checkbox[0," .. y .. ";flag_main_caves;" ..
			fgettext("Caves") .. ";"..strflag(flags.main, "caves").."]"
		y = y + 0.5

		form = form .. "checkbox[0,"..y..";flag_main_dungeons;" ..
			fgettext("Dungeons") .. ";"..strflag(flags.main, "dungeons").."]"
		y = y + 0.5

		-- TRANSLATORS: Map generator decorations (used for structures, trees, plants, and more)
		local d_name = fgettext("Decorations")
		local d_tt
		if mapgen == "v6" then
			d_tt = fgettext("Structures appearing on the terrain (no effect on trees and jungle grass created by v6)")
		else
			d_tt = fgettext("Structures appearing on the terrain, typically trees and plants")
		end
		form = form .. "checkbox[0,"..y..";flag_main_decorations;" ..
			d_name .. ";" ..
			strflag(flags.main, "decorations").."]" ..
			"tooltip[flag_mg_decorations;" ..
			d_tt ..
			"]"
		y = y + 0.5

		form = form .. "tooltip[flag_main_caves;" ..
		fgettext("Network of tunnels and caves")
		.. "]"
		return form, y
	end

	local mg_specific_flags = function(mapgen, y)
		if not flag_checkboxes[mapgen] then
			return "", y
		end
		if disallowed_mapgen_settings["mg"..mapgen.."_spflags"] then
			return "", y
		end
		local form = ""
		for _, tab in pairs(flag_checkboxes[mapgen]) do
			local id = "flag_"..mapgen.."_"..tab[1]:gsub("_", "-")
			form = form .. ("checkbox[0,%f;%s;%s;%s]"):
				format(y, id, tab[2], strflag(flags[mapgen], tab[1]))

			if tab[3] then
				form = form .. "tooltip["..id..";"..tab[3].."]"
			end
			y = y + 0.5
		end

		if mapgen ~= "v6" then
			-- No special treatment
			return form, y
		end
		-- Special treatment for v6 (add biome widgets)

		-- Biome type (jungles, snowbiomes)
		local biometype
		if flags.v6.snowbiomes == true then
			biometype = 1
		elseif flags.v6.jungles == true  then
			biometype = 2
		else
			biometype = 3
		end
		y = y + 0.3

		form = form .. "label[0,"..(y+0.1)..";" .. fgettext("Biomes") .. "]"
		y = y + 0.6

		form = form .. "dropdown[0,"..y..";6.3;mgv6_biomes;"
		for b=1, #mgv6_biomes do
			form = form .. mgv6_biomes[b][1]
			if b < #mgv6_biomes then
				form = form .. ","
			end
		end
		form = form .. ";" .. biometype.. "]"

		-- biomeblend
		y = y + 0.55
		form = form .. "checkbox[0,"..y..";flag_v6_biomeblend;" ..
			-- TRANSLATORS: Smooth transition between biomes
			fgettext("Biome blending") .. ";"..strflag(flags.v6, "biomeblend").."]" ..
			"tooltip[flag_v6_biomeblend;" ..
			fgettext("Smooth transition between biomes") .. "]"

		return form, y
	end

	local y_start = 0.0
	local y = y_start
	local str_flags, str_spflags
	local label_flags, label_spflags = "", ""
	y = y + 0.3
	str_flags, y = mg_main_flags(current_mg, y)
	if str_flags ~= "" then
		label_flags = "label[0,"..y_start..";" .. fgettext("Mapgen flags") .. "]"
		y_start = y + 0.4
	else
		y_start = 0.0
	end
	y = y_start + 0.3
	str_spflags = mg_specific_flags(current_mg, y)
	if str_spflags ~= "" then
		label_spflags = "label[0,"..y_start..";" .. fgettext("Mapgen-specific flags") .. "]"
	end

	local retval =
		"size[12.25,7.4,true]" ..

		-- Left side
		"container[0,0]"..
		"field[0.3,0.6;6,0.5;te_world_name;" ..
		fgettext("World name") ..
		";" .. core.formspec_escape(dialogdata.worldname) .. "]" ..
		"set_focus[te_world_name;false]"

	if not disallowed_mapgen_settings["seed"] then

		retval = retval .. "field[0.3,1.7;6,0.5;te_seed;" ..
				-- TRANSLATORS: Value for randomness
				fgettext("Seed") ..
				";".. core.formspec_escape(dialogdata.seed) .. "]"

	end

	retval = retval ..
		"label[0,2;" .. fgettext("Mapgen") .. "]"..
		"dropdown[0,2.5;6.3;dd_mapgen;" .. mglist .. ";" .. selindex .. "]"

	-- Warning when making a devtest world
	if game.id == "devtest" then
		retval = retval ..
			"container[0,3.5]" ..
			"box[0,0;5.8,1.7;#ff8800]" ..
			"textarea[0.4,0.1;6,1.8;;;"..
			fgettext("Development Test is meant for developers.") .. "]" ..
			"button[1,1;4,0.5;world_create_open_cdb;" .. fgettext("Install another game") .. "]" ..
			"container_end[]"
	end

	retval = retval ..
		"container_end[]" ..

		-- Right side
		"container[6.2,0]"..
		label_flags .. str_flags ..
		label_spflags .. str_spflags ..
		"container_end[]"..

		-- Menu buttons
		"container[0,6.9]"..
		"button[3.25,0;3,0.5;world_create_cancel;" .. fgettext("Cancel") .. "]" ..
		"button[6.25,0;3,0.5;world_create_confirm;" .. fgettext("Create") .. "]" ..
		"container_end[]"

	return retval

end

local function create_world_buttonhandler(this, fields)
	-- lantern layout: map its controls onto the classic field names
	if fields.world_create_cancel_x then
		fields.world_create_cancel = true
	end
	for k in pairs(fields) do
		local mg = k:match("^mgchip_(.+)$")
		if mg then
			fields.dd_mapgen = mg
		end
		local fk = k:match("^tog(flag_.+)$")
		if fk then
			local split = string.split(fk, "_", nil, 3)
			local ftable = this.data.flags[split[2]]
			local flag = string.gsub(split[3], "-", "_")
			fields[fk] = tostring(not (ftable and ftable[flag]))
		end
	end
	if not fields.dd_mapgen and (fields.world_create_confirm or fields.key_enter) then
		fields.dd_mapgen = this.data.mg
	end

	if fields["world_create_open_cdb"] then
		local dlg = create_contentdb_dlg("game")
		dlg:set_parent(this.parent)
		this:delete()
		this.parent:hide()
		dlg:show()
		return true
	end

	if fields["world_create_confirm"] or
		fields["key_enter"] then

		if fields["key_enter"] then
			-- HACK: This timestamp prevents double-triggering when pressing Enter on an input box
			-- and releasing it on a button[] or textlist[] due to instant formspec updates.
			this.parent.dlg_create_world_closed_at = core.get_us_time()
		end

		local worldname = fields["te_world_name"]
		local game, _ = pkgmgr.find_by_gameid(core.settings:get("menu_last_game"))

		local message
		if game == nil then
			message = fgettext_ne("No game selected")
		end

		if message == nil then
			-- For unnamed worlds use the generated name 'world<number>',
			-- where the number increments: it is set to 1 larger than the largest
			-- generated name number found.
			if worldname == "" then
				local worldnum_max = 0
				for _, world in ipairs(menudata.worldlist:get_list()) do
					if world.name:match("^world%d+$") then
						local worldnum = tonumber(world.name:sub(6))
						worldnum_max = math.max(worldnum_max, worldnum)
					end
				end
				worldname = "world" .. worldnum_max + 1
			end

			if menudata.worldlist:uid_exists_raw(worldname) then
				message = fgettext_ne("A world named \"$1\" already exists", worldname)
			end
		end

		if message == nil then
			this.data.seed = fields["te_seed"] or ""
			this.data.mg = fields["dd_mapgen"]

			-- actual names as used by engine
			local settings = {
				fixed_map_seed = this.data.seed,
				mg_name = this.data.mg,
				mg_flags = table_to_flags(this.data.flags.main),
				mgv5_spflags = table_to_flags(this.data.flags.v5),
				mgv6_spflags = table_to_flags(this.data.flags.v6),
				mgv7_spflags = table_to_flags(this.data.flags.v7),
				mgfractal_spflags = table_to_flags(this.data.flags.fractal),
				mgcarpathian_spflags = table_to_flags(this.data.flags.carpathian),
				mgvalleys_spflags = table_to_flags(this.data.flags.valleys),
				mgflat_spflags = table_to_flags(this.data.flags.flat),
			}
			message = core.create_world(worldname, game.id, settings)
		end

		if message == nil then
			core.settings:set("menu_last_game", game.id)
			menudata.worldlist:set_filtercriteria(game.id)
			menudata.worldlist:refresh()
			core.settings:set("mainmenu_last_selected_world",
					menudata.worldlist:raw_index_by_uid(worldname))
		end

		gamedata.errormessage = message
		this:delete()
		return true
	end

	this.data.worldname = fields["te_world_name"]
	this.data.seed = fields["te_seed"] or ""

	if fields["games"] then
		local gameindex = core.get_textlist_index("games")
		core.settings:set("menu_last_game", pkgmgr.games[gameindex].id)
		return true
	end

	for k,v in pairs(fields) do
		local split = string.split(k, "_", nil, 3)
		if split and split[1] == "flag" then
			-- We replaced the underscore of flag names with a dash.
			local flag = string.gsub(split[3], "-", "_")
			local ftable = this.data.flags[split[2]]
			assert(ftable)
			ftable[flag] = v == "true"
			return true
		end
	end

	if fields["world_create_cancel"] then
		this:delete()
		return true
	end

	if fields["mgv6_biomes"] then
		local entry = core.formspec_escape(fields["mgv6_biomes"])
		for b=1, #mgv6_biomes do
			if entry == mgv6_biomes[b][1] then
				local ftable = this.data.flags.v6
				ftable.jungles = mgv6_biomes[b][2].jungles
				ftable.snowbiomes = mgv6_biomes[b][2].snowbiomes
				return true
			end
		end
	end

	if fields["dd_mapgen"] then
		this.data.mg = fields["dd_mapgen"]
		return true
	end

	return false
end


function create_create_world_dlg()
	local retval = dialog_create("sp_create_world",
					create_world_formspec,
					create_world_buttonhandler,
					nil)
	retval.data = {
		worldname = "",
		-- settings the world is created with:
		seed = core.settings:get("fixed_map_seed") or "",
		flags = {
			main = core.settings:get_flags("mg_flags"),
			v5 = core.settings:get_flags("mgv5_spflags"),
			v6 = core.settings:get_flags("mgv6_spflags"),
			v7 = core.settings:get_flags("mgv7_spflags"),
			fractal = core.settings:get_flags("mgfractal_spflags"),
			carpathian = core.settings:get_flags("mgcarpathian_spflags"),
			valleys = core.settings:get_flags("mgvalleys_spflags"),
			flat = core.settings:get_flags("mgflat_spflags"),
		}
	}

	return retval
end
