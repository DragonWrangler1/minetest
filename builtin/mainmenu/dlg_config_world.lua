-- Luanti
-- Copyright (C) 2013 sapier
-- SPDX-License-Identifier: LGPL-2.1-or-later

--------------------------------------------------------------------------------

local enabled_all = false

local function modname_valid(name)
	return not name:find("[^a-z0-9_]")
end

local function init_data(data)
	-- Note: `pkgmgr.global_mods` is similar, but without the world + gameid filter.

	data.list = filterlist.create(
		pkgmgr.preparemodlist,
		pkgmgr.comparemod,
		function(element, uid)
			if element.name == uid then
				return true
			end
		end,
		nil,
		{
			worldpath = data.worldspec.path,
			gameid = data.worldspec.gameid
		}
	)

	if data.selected_mod > data.list:size() then
		data.selected_mod = 0
	end

	-- Sorting is already done by pgkmgr.get_mods
end


-- Returns errors errors and a list of all enabled mods (inc. game and world mods)
--
-- `with_errors` is a table from mod virtual path to `{ type = "error" | "warning" }`.
-- `enabled_mods_by_name` is a table from mod virtual path to `true`.
--
-- @param world_path Path to the world
-- @param all_mods List of mods, with `enabled` property.
-- @returns with_errors, enabled_mods_by_name
local function check_mod_configuration(world_path, all_mods)
	-- Build up lookup tables for enabled mods and all mods by vpath
	local enabled_mod_paths = {}
	local all_mods_by_vpath = {}
	for _, mod in ipairs(all_mods)  do
		if mod.type == "mod" then
			all_mods_by_vpath[mod.virtual_path] = mod
		end
		if mod.enabled then
			enabled_mod_paths[mod.virtual_path] = mod.path
		end
	end

	-- Use the engine's mod configuration code to resolve dependencies and return any errors
	local config_status = core.check_mod_configuration(world_path, enabled_mod_paths)

	-- Build the list of enabled mod virtual paths
	local enabled_mods_by_name = {}
	for _, mod in ipairs(config_status.satisfied_mods) do
		assert(mod.virtual_path ~= "")
		enabled_mods_by_name[mod.name] = all_mods_by_vpath[mod.virtual_path] or mod
	end
	for _, mod in ipairs(config_status.unsatisfied_mods) do
		assert(mod.virtual_path ~= "")
		enabled_mods_by_name[mod.name] = all_mods_by_vpath[mod.virtual_path] or mod
	end

	-- Build the table of errors
	local with_error = {}
	for _, mod in ipairs(config_status.unsatisfied_mods) do
		local error = { type = "warning" }
		with_error[mod.virtual_path] = error

		for _, depname in ipairs(mod.unsatisfied_depends) do
			if not enabled_mods_by_name[depname] then
				error.type = "error"
				break
			end
		end
	end

	return with_error, enabled_mods_by_name
end


-- "lantern" layout: full-window page with the mod list on the left and the
-- selected mod's details on the right.
local function get_formspec_lantern(data, all_mods, with_error, enabled_mods_by_name, mod)
	local C = lantern.colors
	local W, H, px = lantern.get_screen(24, 11)
	local function dp(v) return lantern.dp(v, px) end
	local lh = lantern.line_height(px, 0.5)
	local bh = dp(34)
	local M = W >= 24 and 0.9 or 0.6
	local fs = {
		("formspec_version[6]size[%f,%f,false]padding[0,0]position[0.5,0.5]anchor[0.5,0.5]"):format(W, H),
		"bgcolor[;neither]",
		lantern.shade(),
	}
	local function add(...)
		for i = 1, select("#", ...) do
			fs[#fs + 1] = select(i, ...)
		end
	end
	local function bw(label, extra)
		return lantern.text_width(label, px) + dp(32 + (extra or 0))
	end

	-- counts
	local total, enabled = 0, 0
	for _, m in ipairs(data.list:get_raw_list()) do
		if m.type == "mod" and not m.is_modpack and not m.always_on then
			total = total + 1
			if m.enabled then
				enabled = enabled + 1
			end
		end
	end

	-- Header
	local x0, y0 = M, M
	local cw = W - 2 * M
	add(lantern.button_style("btn_config_world_cancel_back", "secondary"),
		("button[%f,%f;%f,%f;btn_config_world_cancel_back;<]"):format(x0, y0 + dp(6), bh, bh),
		"tooltip[btn_config_world_cancel_back;" .. fgettext("Back without saving") .. "]",
		lantern.caption(x0 + bh + dp(14), y0 + dp(12), fgettext("WORLD MODS"), C.amber),
		lantern.heading(x0 + bh + dp(14), y0 + dp(12) + lh * 1.1, core.formspec_escape(data.worldspec.name), 1.6))
	local status = fgettext_ne("$1 of $2 mods enabled", enabled, total)
	add(("style_type[label;textcolor=%s;font_size=*0.9]label[%f,%f;%s]style_type[label;textcolor=;font_size=]"):format(
			C.muted, x0 + cw - lantern.text_width(status, px, 0.9), y0 + dp(24), core.formspec_escape(status)))

	-- Geometry
	local top = y0 + dp(80)
	local footer_y = H - M - bh
	local DW = math.max(dp(340), math.min(dp(400), cw * 0.3))
	local LW = cw - DW - dp(20)
	local list_h = footer_y - dp(18) - top

	-- Mod list
	local rows = {}
	local list = data.list:get_list()
	local use_technical_names = core.settings:get_bool("show_technical_names")
	for i, v in ipairs(list) do
		local state = 0
		local color = C.text
		local depth = 0
		if v.modpack and v.modpack ~= "" then
			depth = 1
		end
		if v.type == "game" or v.type == "worldmods" then
			state, color = 4, C.cyan_light
		elseif v.is_modpack then
			local any_on, any_off = false, false
			for _, m in ipairs(data.list:get_raw_list()) do
				if m.modpack == v.name and m.parent_dir == v.path then
					if m.enabled then any_on = true else any_off = true end
				end
			end
			state = any_on and 1 or 0
			color = any_off and C.muted or C.amber_light
		elseif v.always_on then
			state, color = 4, C.dim
		elseif v.enabled then
			state = 1
		else
			color = C.muted
		end
		local err = with_error[v.virtual_path or v.path]
		if err and (v.enabled or v.always_on) then
			state = err.type == "error" and 3 or 2
		end
		local title = v.type == "game" and fgettext_ne("Game mods (always on)") or
				v.type == "worldmods" and fgettext_ne("World mods") or
				(not use_technical_names and v.title or v.name)
		local desc = (v.description or ""):gsub("\n.*", "")
		if #desc > 70 then
			desc = desc:sub(1, 68) .. "…"
		end
		rows[#rows + 1] = table.concat({ color, depth, state, core.formspec_escape(title),
			"#8E8A82", core.formspec_escape(desc) }, ",")
	end
	add(lantern.panel(x0, top, LW, list_h, "lantern_glass.png"),
		"tableoptions[background=#00000000;border=false;highlight=#F2A54133;highlight_text=#FFFFFF]",
		"tablecolumns[color;tree;image,align=inline,width=2.4",
			",0=", lantern.tex("lantern_switch_off.png"),
			",1=", lantern.tex("lantern_switch_on.png"),
			",2=", core.formspec_escape(defaulttexturedir .. "error_icon_orange.png"),
			",3=", core.formspec_escape(defaulttexturedir .. "error_icon_red.png"),
			",4=", core.formspec_escape(defaulttexturedir .. "blank.png"),
			";text,padding=0.6;color;text,padding=1]",
		("table[%f,%f;%f,%f;world_config_modlist;%s;%d]"):format(x0 + dp(10), top + dp(10), LW - dp(20), list_h - dp(20),
			table.concat(rows, ","), data.selected_mod))

	-- Details
	local dx = x0 + LW + dp(20)
	add(lantern.panel(dx, top, DW, list_h))
	local ix, iw = dx + dp(22), DW - dp(44)
	local y = top + dp(22) + lh * 0.6
	if mod.name == "" then
		add(("style_type[label;textcolor=%s]label[%f,%f;%s]style_type[label;textcolor=]"):format(C.muted, ix, y,
				fgettext("Select a mod to see its details.")))
	else
		local info = core.get_content_info(mod.path)
		local title = mod.type == "game" and fgettext_ne("Game mods") or
				mod.type == "worldmods" and fgettext_ne("World mods") or (info.title ~= "" and info.title or mod.name)
		add(lantern.heading(ix, y, core.formspec_escape(title), 1.35))
		y = y + lh * 1.2
		local kind
		if mod.is_modpack then
			local n = 0
			for _, m in ipairs(data.list:get_raw_list()) do
				if m.modpack == mod.name and m.parent_dir == mod.path then n = n + 1 end
			end
			kind = fgettext_ne("Modpack · $1 mods", n)
		elseif mod.type == "game" or mod.type == "worldmods" or mod.always_on then
			kind = fgettext_ne("Always on")
		else
			kind = mod.name
		end
		if info.author and info.author ~= "" then
			kind = kind .. "  ·  " .. fgettext_ne("by $1", info.author)
		end
		add(("style_type[label;font_size=*0.85;textcolor=%s]label[%f,%f;%s]style_type[label;font_size=;textcolor=]"):format(
				C.dim, ix, y, core.formspec_escape(kind)))
		y = y + lh * 0.9

		-- Enable switch (top right)
		if not mod.always_on then
			local on
			if mod.is_modpack then
				on = pkgmgr.is_modpack_entirely_enabled(data.list:get_raw_list(), mod)
			else
				on = mod.enabled
			end
			add("style[lantern_mod_toggle;border=false;bgimg=;bgcolor=#0000;padding=0]",
				("image_button[%f,%f;%f,%f;%s;lantern_mod_toggle;]"):format(ix + iw - dp(40), top + dp(22),
					dp(40), dp(23), lantern.tex(on and "lantern_switch_on.png" or "lantern_switch_off.png")),
				"tooltip[lantern_mod_toggle;" .. (on and fgettext("Disable") or fgettext("Enable")) .. "]")
		end

		-- Dependencies as hypertext
		local ht = { ("<global color=%s size=14><tag name=h color=#8E8A82 size=11><tag name=ok color=%s>" ..
				"<tag name=bad color=#F2B3A8><tag name=warn color=%s><tag name=dim color=#8E8A82>"):format(
				C.nav_text, C.text, C.amber_light) }
		local desc = info.description or ""
		if mod.type == "worldmods" then
			desc = fgettext_ne("Mods located inside the world folder.")
		end
		if desc ~= "" then
			ht[#ht + 1] = core.hypertext_escape(desc) .. "\n\n"
		end
		if mod.type == "mod" and not mod.is_modpack then
			local hard, soft = pkgmgr.get_dependencies(mod.path)
			local missing = {}
			local function dep_list(deps, optional)
				local out = {}
				for _, name in ipairs(deps) do
					local dep = enabled_mods_by_name[name]
					local tag
					if dep and with_error[dep.virtual_path] then
						tag = "warn"
					elseif dep then
						tag = "ok"
					elseif optional then
						tag = "dim"
					else
						tag = "bad"
						missing[#missing + 1] = name
					end
					out[#out + 1] = ("<%s>%s%s</%s>"):format(tag, core.hypertext_escape(name),
							tag == "ok" and " ✓" or "", tag)
				end
				return table.concat(out, "   ")
			end
			local hard_s = dep_list(hard, false)
			local soft_s = dep_list(soft, true)
			if (mod.enabled or mod.always_on) and #missing > 0 then
				ht[#ht + 1] = "<warn><b>" .. core.hypertext_escape(fgettext_ne("Missing: $1",
						table.concat(missing, ", "))) .. "</b></warn>\n\n"
			elseif not mod.enabled and #hard > 0 then
				ht[#ht + 1] = "<warn>" .. core.hypertext_escape(fgettext_ne(
						"Enabling this also turns on the mods it needs.")) .. "</warn>\n\n"
			end
			ht[#ht + 1] = "<h><b>" .. core.hypertext_escape(fgettext_ne("DEPENDS ON")) .. "</b></h>\n"
			ht[#ht + 1] = (hard_s ~= "" and hard_s or "<dim>" .. fgettext_ne("Nothing") .. "</dim>") .. "\n\n"
			ht[#ht + 1] = "<h><b>" .. core.hypertext_escape(fgettext_ne("OPTIONAL")) .. "</b></h>\n"
			ht[#ht + 1] = (soft_s ~= "" and soft_s or "<dim>" .. fgettext_ne("Nothing") .. "</dim>") .. "\n"
		end
		add(("hypertext[%f,%f;%f,%f;lantern_mod_info;%s]"):format(ix, y, iw, top + list_h - dp(16) - y,
				core.formspec_escape(table.concat(ht))))
	end

	-- Footer
	local fx = x0
	local all_name = enabled_all and "btn_disable_all_mods" or "btn_enable_all_mods"
	local all_label = enabled_all and fgettext_ne("Disable all") or fgettext_ne("Enable all")
	local w1 = bw(all_label)
	add(lantern.button_style(all_name .. ",btn_config_world_cdb", "secondary"),
		("button[%f,%f;%f,%f;%s;%s]"):format(fx, footer_y, w1, bh, all_name, core.formspec_escape(all_label)))
	fx = fx + w1 + dp(10)
	local cdb_label = fgettext_ne("Find more mods")
	add(("button[%f,%f;%f,%f;btn_config_world_cdb;%s]"):format(fx, footer_y, bw(cdb_label), bh,
			core.formspec_escape(cdb_label)))
	local save_l, cancel_l = fgettext_ne("Save"), fgettext_ne("Cancel")
	local sw, cw2 = bw(save_l, 16), bw(cancel_l)
	add(lantern.button_style("btn_config_world_save", "primary", "font=bold"),
		("button[%f,%f;%f,%f;btn_config_world_save;%s]"):format(x0 + cw - sw, footer_y, sw, bh,
			core.formspec_escape(save_l)),
		lantern.button_style("btn_config_world_cancel", "secondary"),
		("button[%f,%f;%f,%f;btn_config_world_cancel;%s]"):format(x0 + cw - sw - dp(10) - cw2, footer_y, cw2, bh,
			core.formspec_escape(cancel_l)))

	return table.concat(fs)
end

local function get_formspec(data)
	if not data.list then
		init_data(data)
	end

	local all_mods = data.list:get_list()
	local with_error, enabled_mods_by_name = check_mod_configuration(data.worldspec.path, all_mods)

	local mod = all_mods[data.selected_mod] or {name = ""}

	if lantern.enabled() then
		return get_formspec_lantern(data, all_mods, with_error, enabled_mods_by_name, mod)
	end

	local retval =
		"size[11.5,7.5,true]" ..
		"label[0.5,0;" .. fgettext("World:") .. "]" ..
		"label[1.75,0;" .. core.formspec_escape(data.worldspec.name) .. "]"

	if mod.is_modpack or mod.type == "game" then
		local info = core.formspec_escape(
			core.get_content_info(mod.path).description)
		if info == "" then
			if mod.is_modpack then
				info = fgettext("No modpack description provided.")
			else
				info = fgettext("No game description provided.")
			end
		end
		retval = retval ..
			"textarea[0.25,0.7;5.75,7.2;;" .. info .. ";]"
	elseif mod.type == "worldmods" then
		retval = retval ..
			"textarea[0.25,0.7;5.75,7.2;;" ..
			fgettext("Mods located inside the world folder.") .. ";]"
	else
		local hard_deps, soft_deps = pkgmgr.get_dependencies(mod.path)

		-- Add error messages to dep lists
		if mod.enabled or mod.always_on then
			for i, dep_name in ipairs(hard_deps) do
				local dep = enabled_mods_by_name[dep_name]
				if not dep then
					-- TRANSLATORS: Displayed when a mod dependency is unsatisfied
					hard_deps[i] = mt_color_red .. dep_name .. " " .. fgettext("(Unsatisfied)")
				elseif with_error[dep.virtual_path] then
					-- TRANSLATORS: Message in the mod list when a mod is enabled with error
					hard_deps[i] = mt_color_orange .. dep_name .. " " .. fgettext("(Enabled, has error)")
				else
					hard_deps[i] = mt_color_green .. dep_name
				end
			end
			for i, dep_name in ipairs(soft_deps) do
				local dep = enabled_mods_by_name[dep_name]
				if dep and with_error[dep.virtual_path] then
					soft_deps[i] = mt_color_orange .. dep_name .. " " .. fgettext("(Enabled, has error)")
				elseif dep then
					soft_deps[i] = mt_color_green .. dep_name
				end
			end
		end

		local hard_deps_str = table.concat(hard_deps, ",")
		local soft_deps_str = table.concat(soft_deps, ",")

		retval = retval ..
			"label[0,0.7;" .. fgettext("Mod:") .. "]" ..
			"label[0.75,0.7;" .. mod.name .. "]"

		if hard_deps_str == "" then
			if soft_deps_str == "" then
				retval = retval ..
					"label[0,1.25;" ..
					-- TRANSLATORS: About mod dependencies
					fgettext("No (optional) dependencies") .. "]"
			else
				retval = retval ..
					-- TRANSLATORS: About mod dependencies
					"label[0,1.25;" .. fgettext("No hard dependencies") ..
					"]" ..
					-- TRANSLATORS: About mod dependencies
					"label[0,1.75;" .. fgettext("Optional dependencies:") ..
					"]" ..
					"textlist[0,2.25;5,4;world_config_optdepends;" ..
					soft_deps_str .. ";0]"
			end
		else
			if soft_deps_str == "" then
				retval = retval ..
					-- TRANSLATORS: About mod dependencies
					"label[0,1.25;" .. fgettext("Dependencies:") .. "]" ..
					"textlist[0,1.75;5,4;world_config_depends;" ..
					hard_deps_str .. ";0]" ..
					-- TRANSLATORS: About mod dependencies
					"label[0,6;" .. fgettext("No optional dependencies") .. "]"
			else
				retval = retval ..
					-- TRANSLATORS: About mod dependencies
					"label[0,1.25;" .. fgettext("Dependencies:") .. "]" ..
					"textlist[0,1.75;5,2.125;world_config_depends;" ..
					hard_deps_str .. ";0]" ..
					-- TRANSLATORS: About mod dependencies
					"label[0,3.9;" .. fgettext("Optional dependencies:") ..
					"]" ..
					"textlist[0,4.375;5,1.8;world_config_optdepends;" ..
					soft_deps_str .. ";0]"
			end
		end
	end

	retval = retval ..
		"button[3.25,7;2.5,0.5;btn_config_world_cancel;" ..
		fgettext("Cancel") .. "]" ..
		"button[5.75,7;2.5,0.5;btn_config_world_save;" ..
		fgettext("Save") .. "]" ..
		"button[9,7;2.5,0.5;btn_config_world_cdb;" ..
		fgettext("Find More Mods") .. "]"

	if mod.name ~= "" and not mod.always_on then
		if mod.is_modpack then
			if pkgmgr.is_modpack_entirely_enabled(data.list:get_raw_list(), mod) then
				retval = retval ..
					"button[5.5,0.125;3,0.5;btn_mp_disable;" ..
					fgettext("Disable modpack") .. "]"
			else
				retval = retval ..
					"button[5.5,0.125;3,0.5;btn_mp_enable;" ..
					fgettext("Enable modpack") .. "]"
			end
		else
			retval = retval ..
				"checkbox[5.5,-0.125;cb_mod_enable;" .. fgettext("enabled") ..
				";" .. tostring(mod.enabled) .. "]"
		end
	end
	if enabled_all then
		retval = retval ..
			"button[8.95,0.125;2.5,0.5;btn_disable_all_mods;" ..
			fgettext("Disable all") .. "]"
	else
		retval = retval ..
			"button[8.95,0.125;2.5,0.5;btn_enable_all_mods;" ..
			fgettext("Enable all") .. "]"
	end

	local use_technical_names = core.settings:get_bool("show_technical_names")

	return retval ..
		"tablecolumns[color;tree;image,align=inline,width=1.5,0=" .. core.formspec_escape(defaulttexturedir .. "blank.png") ..
			",1=" .. core.formspec_escape(defaulttexturedir .. "checkbox_16.png") ..
			",2=" .. core.formspec_escape(defaulttexturedir .. "error_icon_orange.png") ..
			",3=" .. core.formspec_escape(defaulttexturedir .. "error_icon_red.png") .. ";text]" ..
		"table[5.5,0.75;5.75,6;world_config_modlist;" ..
		pkgmgr.render_packagelist(data.list, use_technical_names, with_error) .. ";" .. data.selected_mod .."]"
end

local function handle_buttons(this, fields)
	if fields.btn_config_world_cancel_back then
		fields.btn_config_world_cancel = true
	end
	if fields.lantern_mod_toggle then
		local mod = this.data.list:get_list()[this.data.selected_mod]
		if mod and not mod.always_on then
			if mod.is_modpack then
				pkgmgr.enable_mod(this, not pkgmgr.is_modpack_entirely_enabled(this.data.list:get_raw_list(), mod))
			else
				pkgmgr.enable_mod(this, not mod.enabled)
			end
		end
		return true
	end
	if fields.world_config_modlist then
		local event = core.explode_table_event(fields.world_config_modlist)
		this.data.selected_mod = event.row
		core.settings:set("world_config_selected_mod", event.row)

		if event.type == "DCL" then
			pkgmgr.enable_mod(this)
		end

		return true
	end

	if fields.key_enter then
		pkgmgr.enable_mod(this)
		return true
	end

	if fields.cb_mod_enable ~= nil then
		pkgmgr.enable_mod(this, core.is_yes(fields.cb_mod_enable))
		return true
	end

	if fields.btn_mp_enable ~= nil or
			fields.btn_mp_disable then
		pkgmgr.enable_mod(this, fields.btn_mp_enable ~= nil)
		return true
	end

	if fields.btn_config_world_save then
		local filename = this.data.worldspec.path .. DIR_DELIM .. "world.mt"

		local worldfile = Settings(filename)
		local mods = worldfile:to_table()

		local rawlist = this.data.list:get_raw_list()
		local was_set = {}

		for i = 1, #rawlist do
			local mod = rawlist[i]
			if not mod.is_modpack and not mod.always_on then
				if modname_valid(mod.name) then
					if mod.enabled then
						worldfile:set("load_mod_" .. mod.name, mod.virtual_path)
						was_set[mod.name] = true
					elseif not was_set[mod.name] then
						worldfile:remove("load_mod_" .. mod.name)
					end
				elseif mod.enabled then
					gamedata.errormessage = fgettext_ne("Failed to enable mo" ..
							"d \"$1\" as it contains disallowed characters. " ..
							"Only characters [a-z0-9_] are allowed.",
							mod.name)
				end
				mods["load_mod_" .. mod.name] = nil
			end
		end

		-- Remove mods that are not present anymore
		for key in pairs(mods) do
			if key:sub(1, 9) == "load_mod_" then
				worldfile:remove(key)
			end
		end

		if not worldfile:write() then
			core.log("error", "Failed to write world config file")
		end

		this:delete()
		return true
	end

	if fields.btn_config_world_cancel then
		this:delete()
		return true
	end

	if fields.btn_config_world_cdb then
		this.data.list = nil

		local dlg = create_contentdb_dlg("mod")
		dlg:set_parent(this)
		this:hide()
		dlg:show()
		return true
	end

	if fields.btn_enable_all_mods then
		local list = this.data.list:get_raw_list()

		-- When multiple copies of a mod are installed, we need to avoid enabling multiple of them
		-- at a time. So lets first collect all the enabled mods, and then use this to exclude
		-- multiple enables.

		local was_enabled = {}
		for _, mod in ipairs(list) do
			if not mod.always_on and not mod.is_modpack and mod.enabled then
				was_enabled[mod.name] = true
			end
		end

		for _, mod in ipairs(list) do
			if not mod.always_on and not mod.is_modpack and not was_enabled[mod.name] then
				mod.enabled = true
			end
		end

		enabled_all = true
		return true
	end

	if fields.btn_disable_all_mods then
		local list = this.data.list:get_raw_list()

		for _, mod in ipairs(list) do
			if not mod.always_on and not mod.is_modpack then
				mod.enabled = false
			end
		end
		enabled_all = false
		return true
	end

	return false
end

function create_configure_world_dlg(worldidx)
	local dlg = dialog_create("sp_config_world", get_formspec, handle_buttons)

	dlg.data.selected_mod = tonumber(
			core.settings:get("world_config_selected_mod")) or 0

	dlg.data.worldspec = core.get_worlds()[worldidx]
	if not dlg.data.worldspec then
		dlg:delete()
		return
	end

	dlg.data.worldconfig = pkgmgr.get_worldconfig(dlg.data.worldspec.path)

	if not dlg.data.worldconfig or not dlg.data.worldconfig.id or
			dlg.data.worldconfig.id == "" then
		dlg:delete()
		return
	end

	return dlg
end
