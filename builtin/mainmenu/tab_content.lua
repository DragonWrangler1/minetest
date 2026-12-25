-- Luanti
-- Copyright (C) 2014 sapier
-- Copyright (C) 2018 rubenwardy <rw@rubenwardy.com>
-- SPDX-License-Identifier: LGPL-2.1-or-later


local function get_content_icons(packages_with_updates)
	local ret = {}
	for _, content in ipairs(packages_with_updates) do
		ret[content.virtual_path or content.path] = { type = "update" }
	end
	return ret
end


local SUBTAB_KEYS = { "games", "mods", "txps" }

local packages_raw, packages

local function update_packages()
	pkgmgr.load_all()

	packages_raw = {}
	table.insert_all(packages_raw, pkgmgr.games)
	table.insert_all(packages_raw, pkgmgr.texture_packs)
	table.insert_all(packages_raw, pkgmgr.global_mods:get_list())

	local function get_data()
		return packages_raw
	end

	local function is_equal(element, uid) --uid match
		return (element.type == "game" and element.id == uid) or
				element.name == uid
	end

	local category_types = { game = "games", txp = "txps", mod = "mods", modpack = "mods" }
	local function filter_by_category(element, category)
		return category_types[element.type] == category
	end

	packages = filterlist.create(get_data, pkgmgr.compare_package, is_equal, filter_by_category, {})
end

-- Enabled packs first ordered by priority, then disabled packs alphabetically
local function sort_resources_list(list)
	table.sort(list, function(a, b)
		if a.enabled ~= b.enabled then
			return a.enabled
		end
		if a.enabled then
			return a.order < b.order
		end
		return a.title:lower() < b.title:lower()
	end)
end

local function on_change(type)
	if type == "ENTER" then
		mm_game_theme.set_engine()
		update_packages()
	end
end


local function find_screenshot(pkg)
	for _, ext in ipairs({ "png", "jpg", "jpeg" }) do
		local path = pkg.path .. DIR_DELIM .. "screenshot." .. ext
		local f = io.open(path, "r")
		if f then
			f:close()
			return path
		end
	end
	return defaulttexturedir .. "no_screenshot.png"
end

local function truncate(text, max_w, px, scale)
	if lantern.text_width(text, px, scale) <= max_w then
		return text
	end
	while #text > 1 and lantern.text_width(text .. "…", px, scale) > max_w do
		text = text:sub(1, -2)
	end
	return text .. "…"
end

-- "lantern" layout: pills for the three kinds, a scrolling grid of cards
-- and a details panel for the selected package.
local function get_formspec_lantern(tabview, tabdata, subtab_key, update_icons, update_count)
	local g = tabview.lantern
	local C = lantern.colors
	local function dp(v) return lantern.dp(v, g.px) end
	local fs = {}
	local function add(...)
		for i = 1, select("#", ...) do
			fs[#fs + 1] = select(i, ...)
		end
	end
	local lh = lantern.line_height(g.px, 0.5)
	local bh = dp(34)
	local function bw(label, extra)
		return lantern.text_width(label, g.px) + dp(32 + (extra or 0))
	end

	-- Header
	add(lantern.heading(g.x, g.y + 0.4, fgettext("Content"), 2.0))
	local x = g.x + g.w
	local cdb_label = fgettext_ne("Browse ContentDB")
	local cw = bw(cdb_label)
	x = x - cw
	add(lantern.button_style("btn_contentdb", "primary", "font=bold"),
		("button[%f,%f;%f,%f;btn_contentdb;%s]"):format(x, g.y + dp(4), cw, bh,
			core.formspec_escape(cdb_label)))
	if update_count > 0 then
		local ul = fgettext_ne("Updates · $1", update_count)
		local uw = bw(ul)
		x = x - dp(10) - uw
		add(lantern.button_style("btn_contentdb_updates", "secondary"),
			("button[%f,%f;%f,%f;btn_contentdb_updates;%s]"):format(x, g.y + dp(4), uw, bh,
				core.formspec_escape(ul)))
	end

	-- Kind pills + filter
	local counts = { games = #pkgmgr.games, txps = #pkgmgr.texture_packs, mods = 0 }
	for _, m in ipairs(pkgmgr.global_mods:get_list()) do
		if not m.modpack or m.modpack == "" then
			counts.mods = counts.mods + 1
		end
	end
	local pills = {
		{ fgettext_ne("Games"), counts.games },
		{ fgettext_ne("Mods"), counts.mods },
		{ fgettext_ne("Texture packs"), counts.txps },
	}
	local py = g.y + dp(64)
	local px_ = g.x
	for i, p in ipairs(pills) do
		local label = p[1] .. " · " .. p[2]
		local w = lantern.text_width(label, g.px, 0.9) + dp(28)
		local sel = i == tabdata.subtab
		local name = "content_sub_" .. i
		add(lantern.button_style(name, sel and "pill_selected" or "pill",
				sel and "font=bold;font_size=*0.9" or "font_size=*0.9"),
			("button[%f,%f;%f,%f;%s;%s]"):format(px_, py, w, dp(30), name, core.formspec_escape(label)))
		px_ = px_ + w + dp(8)
	end
	local fw = dp(240)
	add(lantern.panel(g.x + g.w - fw, py - dp(2), fw, bh, "lantern_glass.png"),
		("style[content_filter;border=false;textcolor=%s]"):format(C.text),
		("field[%f,%f;%f,%f;content_filter;;%s]"):format(g.x + g.w - fw + dp(8), py - dp(2), fw - dp(16), bh,
			core.formspec_escape(tabdata.filter or "")),
		"field_enter_after_edit[content_filter;true]",
		("field_close_on_enter[content_filter;false]"))
	if (tabdata.filter or "") == "" then
		add(("style_type[label;textcolor=%s;font_size=*0.9]label[%f,%f;%s]style_type[label;textcolor=;font_size=]"):format(
				C.dim, g.x + g.w - fw + dp(14), py + bh / 2 - dp(2), fgettext("Filter installed…")))
	end

	-- Geometry
	local DW = math.max(dp(340), math.min(dp(380), g.w * 0.3))
	local LW = g.w - DW - dp(20)
	local top = py + bh + dp(18)
	local view_h = g.y + g.h - top

	-- Cards
	local list = packages:get_list()
	local query = (tabdata.filter or ""):lower()
	local cards = {}
	for i, pkg in ipairs(list) do
		local title = pkg.title or pkg.name
		if (not pkg.modpack or pkg.modpack == "") and
				(query == "" or title:lower():find(query, 1, true) or pkg.name:lower():find(query, 1, true)) then
			cards[#cards + 1] = i
		end
	end
	local cols = LW >= dp(760) and 3 or 2
	local gap = dp(14)
	local card_w = (LW - dp(16) - gap * (cols - 1)) / cols
	local img_h = card_w * 0.42
	local card_h = img_h + dp(14) + lh * 2.4
	local rows = math.ceil(#cards / cols)
	local content_h = rows * (card_h + gap)
	local scroll_max = math.max(0, content_h - view_h)
	local factor = 0.05
	local scroll = math.min(tabdata.scroll or 0, math.ceil(scroll_max / factor))

	add(("scroll_container[%f,%f;%f,%f;content_scroll;vertical;%f]"):format(g.x, top, LW - dp(16) + dp(2), view_h, factor))
	for n, i in ipairs(cards) do
		local pkg = list[i]
		local cx = ((n - 1) % cols) * (card_w + gap)
		local cy = math.floor((n - 1) / cols) * (card_h + gap)
		local sel = i == tabdata.selected_pkg
		local name = "content_card_" .. i
		add(lantern.panel(cx, cy, card_w, card_h, sel and "lantern_nav_selected.png" or nil),
			("image[%f,%f;%f,%f;%s]"):format(cx + dp(1), cy + dp(1), card_w - dp(2), img_h,
				core.formspec_escape(find_screenshot(pkg))))
		local tag, tag_color
		if update_icons[pkg.virtual_path or pkg.path] then
			tag, tag_color = fgettext_ne("Update"), C.cyan_light
		elseif pkg.type == "txp" and pkg.enabled then
			tag, tag_color = fgettext_ne("Enabled"), C.amber_light
		elseif pkg.is_modpack then
			tag, tag_color = fgettext_ne("Modpack"), C.muted
		end
		if tag then
			local tw = lantern.text_width(tag, g.px, 0.75) + dp(16)
			add(("box[%f,%f;%f,%f;#080B11C0]"):format(cx + card_w - tw - dp(8), cy + dp(8), tw, dp(20)),
				("style_type[label;font_size=*0.75;textcolor=%s]label[%f,%f;%s]"):format(tag_color,
					cx + card_w - tw, cy + dp(18), core.formspec_escape(tag)))
		end
		local title = truncate(pkg.title or pkg.name, card_w - dp(28), g.px, 1)
		local sub = pkg.author and fgettext_ne("by $1", pkg.author) or pkg.name
		add(("style_type[label;font=bold;font_size=;textcolor=%s]label[%f,%f;%s]"):format(C.text,
				cx + dp(14), cy + img_h + dp(10) + lh * 0.6, core.formspec_escape(title)),
			("style_type[label;font=;font_size=*0.8;textcolor=%s]label[%f,%f;%s]"):format(C.dim,
				cx + dp(14), cy + img_h + dp(10) + lh * 1.7,
				core.formspec_escape(truncate(sub, card_w - dp(28), g.px, 0.8))),
			"style_type[label;font=;font_size=;textcolor=]",
			("style[%s;border=false;bgimg=;bgcolor=#0000]style[%s:hovered;bgcolor=#FFFFFF10]"):format(name, name),
			("button[%f,%f;%f,%f;%s;]"):format(cx, cy, card_w, card_h, name))
	end
	add("scroll_container_end[]")
	if scroll_max > 0 then
		add(("scrollbaroptions[max=%d;smallstep=%d;largestep=%d;thumbsize=%d]"):format(
				math.ceil(scroll_max / factor), math.ceil(card_h / factor / 2),
				math.ceil(view_h / factor), math.ceil(view_h / factor)),
			("scrollbar[%f,%f;%f,%f;vertical;content_scroll;%d]"):format(g.x + LW - dp(10), top, dp(10), view_h, scroll))
	end
	if #cards == 0 then
		add(("style_type[label;textcolor=%s]label[%f,%f;%s]style_type[label;textcolor=]"):format(C.muted,
				g.x + dp(4), top + dp(20), query ~= "" and fgettext("Nothing matches your filter.") or
				fgettext("Nothing installed yet. Browse ContentDB to add some.")))
	end

	-- Details
	local dx = g.x + LW + dp(20)
	local selected_pkg = list[tabdata.selected_pkg]
	add(lantern.panel(dx, top, DW, view_h))
	if not selected_pkg then
		return table.concat(fs)
	end
	local shot_h = DW * 0.42
	add(("image[%f,%f;%f,%f;%s]"):format(dx + dp(1), top + dp(1), DW - dp(2), shot_h,
			core.formspec_escape(find_screenshot(selected_pkg))))
	local ix, iw = dx + dp(22), DW - dp(44)
	local y = top + shot_h + dp(20) + lh * 0.5
	local info = core.get_content_info(selected_pkg.path)
	add(lantern.heading(ix, y, core.formspec_escape(truncate(selected_pkg.title or selected_pkg.name, iw, g.px, 1.4)), 1.4))
	y = y + lh * 1.3
	local meta = {}
	if info.author and info.author ~= "" then
		meta[#meta + 1] = fgettext_ne("by $1", info.author)
	end
	meta[#meta + 1] = selected_pkg.name
	add(("style_type[label;font_size=*0.85;textcolor=%s]label[%f,%f;%s]style_type[label;font_size=;textcolor=]"):format(
			C.dim, ix, y, core.formspec_escape(truncate(table.concat(meta, "  ·  "), iw, g.px, 0.85))))
	y = y + lh * 0.8

	-- bottom buttons
	local by = top + view_h - dp(22) - bh
	local bx = ix
	local function action(name, label, kind, extra)
		local w = bw(label)
		add(lantern.button_style(name, kind, extra), ("button[%f,%f;%f,%f;%s;%s]"):format(bx, by, w, bh, name,
				core.formspec_escape(label)))
		bx = bx + w + dp(8)
	end
	local is_update = update_icons[selected_pkg.virtual_path or selected_pkg.path]
	if is_update then
		action("btn_mod_mgr_update", fgettext_ne("Update"), "primary", "font=bold")
	end
	if selected_pkg.is_modpack then
		action("btn_mod_mgr_rename_modpack", fgettext_ne("Rename"), "secondary")
	elseif selected_pkg.type == "txp" then
		if selected_pkg.enabled then
			action("btn_mod_mgr_disable_txp", fgettext_ne("Disable"), "secondary")
			if selected_pkg.order > 1 then
				action("btn_mod_mgr_txp_move_up", "↑", "secondary")
			end
			if selected_pkg.order < #pkgmgr.get_enabled_texture_packs() then
				action("btn_mod_mgr_txp_move_down", "↓", "secondary")
			end
		else
			action("btn_mod_mgr_use_txp", fgettext_ne("Enable"), "primary", "font=bold")
		end
	end
	if core.may_modify_path(selected_pkg.path) then
		local ul = fgettext_ne("Uninstall")
		local w = bw(ul)
		add(lantern.button_style("btn_mod_mgr_delete_mod", "secondary", "textcolor=#E58A7B"),
			("button[%f,%f;%f,%f;btn_mod_mgr_delete_mod;%s]"):format(ix + iw - w, by, w, bh,
				core.formspec_escape(ul)))
	end

	-- description + dependencies
	local desc = selected_pkg.description and selected_pkg.description:trim() ~= "" and
			selected_pkg.description or fgettext_ne("No package description available")
	if selected_pkg.type == "mod" then
		local hard = table.concat(info.depends or {}, ", ")
		local soft = table.concat(info.optional_depends or {}, ", ")
		desc = desc .. "\n"
		if hard ~= "" then
			desc = desc .. "\n" .. fgettext_ne("Depends on: $1", hard)
		end
		if soft ~= "" then
			desc = desc .. "\n" .. fgettext_ne("Optional: $1", soft)
		end
	end
	local desc_h = by - dp(16) - y
	if desc_h > dp(40) then
		add(("style[content_desc;border=false;textcolor=%s]"):format(C.nav_text),
			("textarea[%f,%f;%f,%f;content_desc;;%s]"):format(ix - dp(4), y, iw + dp(8), desc_h,
				core.formspec_escape(desc)))
	end

	return table.concat(fs)
end

local function get_formspec(tabview, name, tabdata)
	if not packages then
		update_packages()
	end

	tabdata.selected_pkg = tabdata.selected_pkg or 1
	tabdata.subtab = tabdata.subtab or 1

	local subtab_key = SUBTAB_KEYS[tabdata.subtab]
	packages:set_filtercriteria(subtab_key)
	if subtab_key == "txps" then
		sort_resources_list(packages:get_list())
	end

	if tabdata.selected_path then
		for i, pkg in ipairs(packages:get_list()) do
			if pkg.path == tabdata.selected_path then
				tabdata.selected_pkg = i
				break
			end
		end
		tabdata.selected_path = nil
	end

	local use_technical_names = core.settings:get_bool("show_technical_names")

	local packages_with_updates = update_detector.get_all()
	local update_icons = get_content_icons(packages_with_updates)
	local update_count = #packages_with_updates
	if tabview.lantern then
		return get_formspec_lantern(tabview, tabdata, subtab_key, update_icons, update_count)
	end

	local contentdb_label
	if update_count == 0 then
		contentdb_label = fgettext("Browse online content")
	else
		-- TRANSLATORS: $1 = number of available updates
		contentdb_label = fgettext("Browse online content [$1]", update_count)
	end

	local retval = {
		string.format("tabheader[0.4,1.0;6.3,0.6;content_subtab;%s,%s,%s;%i;true;false]",
			fgettext("Games"), fgettext("Mods"), fgettext("Texture packs"), tabdata.subtab),
		"tablecolumns[color;tree;image,align=inline,width=1.5",
			",tooltip=", fgettext("Update available?"),
			",0=", core.formspec_escape(defaulttexturedir .. "blank.png"),
			",4=", core.formspec_escape(defaulttexturedir .. "cdb_update_cropped.png"),
			";text]",
		"table[0.4,1.0;6.3,4.6;pkglist;",
		pkgmgr.render_packagelist(packages, use_technical_names, update_icons),
		";", tabdata.selected_pkg, "]",

		"button[0.4,5.8;6.3,0.9;btn_contentdb;", contentdb_label, "]"
	}

	if subtab_key == "txps" then
		local priority_tooltip = fgettext("Enabled texture packs are applied in priority order.") ..
			"\n" .. fgettext("If two packs provide the same texture, the one listed first wins.")
		table.insert_all(retval, {
			"image[6.2,0.4;0.5,0.5;", core.formspec_escape(defaulttexturedir .. "settings_info.png"), "]",
			"tooltip[6.2,0.4;0.5,0.5;", priority_tooltip, "]",
		})
	end

	local selected_pkg
	if filterlist.size(packages) >= tabdata.selected_pkg then
		selected_pkg = packages:get_list()[tabdata.selected_pkg]
	end

	if selected_pkg then
		local valid_screenshots = {
			-- See also contentdb/app/tasks/importtasks.py, def import_repo_screenshot
			selected_pkg.path .. DIR_DELIM .. "screenshot.png",
			selected_pkg.path .. DIR_DELIM .. "screenshot.jpg",
			selected_pkg.path .. DIR_DELIM .. "screenshot.jpeg",
		}

		-- Check for screenshot being available
		local modscreenshot
		for _, screenshotfilename in ipairs(valid_screenshots) do
			local screenshotfile, err = io.open(screenshotfilename, "r")
			if not err then
				screenshotfile:close()
				modscreenshot = screenshotfilename
				break
			end
		end

		-- Fallback to no_screenshot if no screenshot is avaliable
		if not modscreenshot then
			modscreenshot = defaulttexturedir .. "no_screenshot.png"
		end

		local desc = fgettext("No package description available")
		if selected_pkg.description and selected_pkg.description:trim() ~= "" then
			desc = core.formspec_escape(selected_pkg.description)
		end

		local info = core.get_content_info(selected_pkg.path)

		local title_and_name
		if selected_pkg.type == "game" then
			title_and_name = selected_pkg.title or selected_pkg.name
		else
			title_and_name = (selected_pkg.title or selected_pkg.name) .. "\n" ..
				core.colorize("#BFBFBF", selected_pkg.name)
		end

		local desc_height = 3.2

		if selected_pkg.is_modpack then
			desc_height = 2.1

			table.insert_all(retval, {
				"button[7.1,4.7;8,0.9;btn_mod_mgr_rename_modpack;",
				fgettext("Rename"), "]"
			})
		elseif selected_pkg.type == "mod" then
			-- Show dependencies for mods
			desc = desc .. "\n\n"
			local toadd_hard = table.concat(info.depends or {}, "\n")
			local toadd_soft = table.concat(info.optional_depends or {}, "\n")
			if toadd_hard == "" and toadd_soft == "" then
				desc = desc .. fgettext("No dependencies.")
			else
				if toadd_hard ~= "" then
					desc = desc ..fgettext("Dependencies:") ..
						"\n" .. toadd_hard
				end
				if toadd_soft ~= "" then
					if toadd_hard ~= "" then
						desc = desc .. "\n\n"
					end
					desc = desc .. fgettext("Optional dependencies:") ..
						"\n" .. toadd_soft
				end
			end
		elseif selected_pkg.type == "txp" then
			desc_height = 2.1

			if selected_pkg.enabled then
				table.insert_all(retval, {
					"button[7.1,4.7;4,0.9;btn_mod_mgr_disable_txp;",
					fgettext("Disable Texture Pack"), "]"
				})

				local enabled_count = #pkgmgr.get_enabled_texture_packs()
				if selected_pkg.order > 1 then
					table.insert_all(retval, {
						"button[11.1,4.7;2,0.9;btn_mod_mgr_txp_move_up;",
						fgettext("Move Up"), "]"
					})
				end
				if selected_pkg.order < enabled_count then
					table.insert_all(retval, {
						"button[13.1,4.7;2,0.9;btn_mod_mgr_txp_move_down;",
						fgettext("Move Down"), "]"
					})
				end
			else
				table.insert_all(retval, {
					"button[7.1,4.7;4,0.9;btn_mod_mgr_use_txp;",
					fgettext("Enable Texture Pack"), "]"
				})
			end
		end

		table.insert_all(retval, {
			"image[7.1,0.2;3,2;", core.formspec_escape(modscreenshot), "]",
			"label[10.5,1;", core.formspec_escape(title_and_name), "]",
			"box[7.1,2.4;8,", tostring(desc_height), ";", lantern.enabled() and "#00000066" or "#000", "]",
			"textarea[7.1,2.4;8,", tostring(desc_height), ";;;", desc, "]",
		})

		if core.may_modify_path(selected_pkg.path) then
			table.insert_all(retval, {
				"button[7.1,5.8;4,0.9;btn_mod_mgr_delete_mod;",
				fgettext("Uninstall"), "]"
			})
		end

		if update_icons[selected_pkg.virtual_path or selected_pkg.path] then
			table.insert_all(retval, {
				"button[11.1,5.8;4,0.9;btn_mod_mgr_update;",
				fgettext("Update"), "]"
			})
		end
	end

	return table.concat(retval)
end

local function handle_doubleclick(pkg, tabdata)
	if pkg.type == "txp" then
		pkgmgr.set_texture_pack_enabled(pkg.path, not pkg.enabled)
		tabdata.selected_path = pkg.path
		packages = nil
		pkgmgr.reload_texture_packs()

		mm_game_theme.init()
		mm_game_theme.set_engine()
	end
end

local function handle_buttons(tabview, fields, tabname, tabdata)

	if fields.content_subtab then
		tabdata.subtab = tonumber(fields.content_subtab)
		tabdata.selected_pkg = 1
		return true
	end

	-- lantern layout
	if fields.content_scroll then
		local e = core.explode_scrollbar_event(fields.content_scroll)
		if e.type == "CHG" then
			tabdata.scroll = e.value
		end
	end
	if fields.content_filter and fields.content_filter ~= (tabdata.filter or "") then
		tabdata.filter = fields.content_filter
		tabdata.scroll = 0
		return true
	end
	for i = 1, 3 do
		if fields["content_sub_" .. i] then
			tabdata.subtab = i
			tabdata.selected_pkg = 1
			tabdata.scroll = 0
			return true
		end
	end
	for k in pairs(fields) do
		local i = k:match("^content_card_(%d+)$")
		if i then
			tabdata.selected_pkg = tonumber(i)
			return true
		end
	end
	if fields.btn_contentdb_updates then
		fields.btn_contentdb = true
	end

	if fields.pkglist then
		local event = core.explode_table_event(fields.pkglist)
		tabdata.selected_pkg = event.row
		if event.type == "DCL" then
			handle_doubleclick(packages:get_list()[tabdata.selected_pkg], tabdata)
		end
		return true
	end

	if fields.btn_contentdb then
		local dlg = create_contentdb_dlg()
		dlg:set_parent(tabview)
		tabview:hide()
		dlg:show()
		packages = nil
		return true
	end

	if fields.btn_mod_mgr_rename_modpack then
		local mod = packages:get_list()[tabdata.selected_pkg]
		local dlg_renamemp = create_rename_modpack_dlg(mod)
		dlg_renamemp:set_parent(tabview)
		tabview:hide()
		dlg_renamemp:show()
		packages = nil
		return true
	end

	if fields.btn_mod_mgr_delete_mod then
		local mod = packages:get_list()[tabdata.selected_pkg]
		local dlg_delmod = create_delete_content_dlg(mod)
		dlg_delmod:set_parent(tabview)
		tabview:hide()
		dlg_delmod:show()
		packages = nil
		return true
	end

	if fields.btn_mod_mgr_update then
		local pkg = packages:get_list()[tabdata.selected_pkg]
		local dlg = create_contentdb_dlg(nil, pkgmgr.get_contentdb_id(pkg))
		dlg:set_parent(tabview)
		tabview:hide()
		dlg:show()
		packages = nil
		return true
	end

	if fields.btn_mod_mgr_use_txp or fields.btn_mod_mgr_disable_txp then
		local pkg = packages:get_list()[tabdata.selected_pkg]
		pkgmgr.set_texture_pack_enabled(pkg.path, fields.btn_mod_mgr_use_txp ~= nil)
		tabdata.selected_path = pkg.path
		packages = nil
		pkgmgr.reload_texture_packs()

		mm_game_theme.init()
		mm_game_theme.set_engine()
		return true
	end

	if fields.btn_mod_mgr_txp_move_up or fields.btn_mod_mgr_txp_move_down then
		local pkg = packages:get_list()[tabdata.selected_pkg]
		local delta = fields.btn_mod_mgr_txp_move_up and -1 or 1
		pkgmgr.move_texture_pack(pkg.path, delta)
		tabdata.selected_path = pkg.path
		packages = nil
		pkgmgr.reload_texture_packs()
		return true
	end

	return false
end

return {
	name = "content",
	caption = function()
		local update_count = core.settings:get_bool("contentdb_enable_updates_indicator") and update_detector.get_count() or 0
		if update_count == 0 then
			return fgettext("Content")
		else
			-- TRANSLATORS: $1 = number of available updates
			return fgettext("Content [$1]", update_count)
		end
	end,
	cbf_formspec = get_formspec,
	cbf_button_handler = handle_buttons,
	on_change = on_change,
	lantern_layout = true,
}
