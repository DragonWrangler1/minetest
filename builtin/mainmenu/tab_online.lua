-- Luanti
-- Copyright (C) 2014 sapier
-- SPDX-License-Identifier: LGPL-2.1-or-later

local function get_sorted_servers()
	local servers = {
		fav = {},
		public = {},
		incompatible = {}
	}

	local favs = serverlistmgr.get_favorites()
	local taken_favs = {}
	local result = menudata.search_result or serverlistmgr.servers
	for _, server in ipairs(result) do
		server.is_favorite = false
		for index, fav in ipairs(favs) do
			if server.address == fav.address and server.port == fav.port then
				taken_favs[index] = true
				server.is_favorite = true
				break
			end
		end
		server.is_compatible = is_server_protocol_compat(server.proto_min, server.proto_max)
		if server.is_favorite then
			table.insert(servers.fav, server)
		elseif server.is_compatible then
			table.insert(servers.public, server)
		else
			table.insert(servers.incompatible, server)
		end
	end

	if not menudata.search_result then
		for index, fav in ipairs(favs) do
			if not taken_favs[index] then
				table.insert(servers.fav, fav)
			end
		end
	end

	return servers
end

local function is_selected_fav(server)
	local address = core.settings:get("address")
	local port = tonumber(core.settings:get("remote_port"))

	for _, fav in ipairs(serverlistmgr.get_favorites()) do
		if address == fav.address and port == fav.port then
			return true
		end
	end
	return false
end

-- Persists the selected server in the "address" and "remote_port" settings

local function set_selected_server(server)
	if server == nil then -- reset selection
		core.settings:remove("address")
		core.settings:remove("remote_port")
		return
	end
	local address = server.address
	local port    = server.port

	if address and port then
		core.settings:set("address", address)
		core.settings:set("remote_port", port)
	end
end

local function find_selected_server()
	local address = core.settings:get("address")
	local port = tonumber(core.settings:get("remote_port"))
	for _, server in ipairs(serverlistmgr.servers) do
		if server.address == address and server.port == port then
			return server
		end
	end
	for _, server in ipairs(serverlistmgr.get_favorites()) do
		if server.address == address and server.port == port then
			return server
		end
	end
end

local function get_table_columns()
	return "tablecolumns[" ..
		-- TRANSLATORS: Also known as "latency"
		"image,tooltip=" .. fgettext("Ping") .. "," ..
		"0=" .. core.formspec_escape(defaulttexturedir .. "blank.png") .. "," ..
		"1=" .. core.formspec_escape(defaulttexturedir .. "server_ping_4.png") .. "," ..
		"2=" .. core.formspec_escape(defaulttexturedir .. "server_ping_3.png") .. "," ..
		"3=" .. core.formspec_escape(defaulttexturedir .. "server_ping_2.png") .. "," ..
		"4=" .. core.formspec_escape(defaulttexturedir .. "server_ping_1.png") .. "," ..
		"5=" .. core.formspec_escape(defaulttexturedir .. "server_favorite.png") .. "," ..
		"6=" .. core.formspec_escape(defaulttexturedir .. "server_public.png") .. "," ..
		"7=" .. core.formspec_escape(defaulttexturedir .. "server_incompatible.png") .. ";" ..
		"color,span=1;" ..
		"text,align=inline;"..
		"color,span=1;" ..
		"text,align=inline,width=4.25;" ..
		"image,tooltip=" .. fgettext("Creative mode") .. "," ..
		"0=" .. core.formspec_escape(defaulttexturedir .. "blank.png") .. "," ..
		"1=" .. core.formspec_escape(defaulttexturedir .. "server_flags_creative.png") .. "," ..
		"align=inline,padding=0.25,width=1.5;" ..
		-- TRANSLATORS: PvP = Player versus Player
		"image,tooltip=" .. fgettext("Damage / PvP") .. "," ..
		"0=" .. core.formspec_escape(defaulttexturedir .. "blank.png") .. "," ..
		"1=" .. core.formspec_escape(defaulttexturedir .. "server_flags_damage.png") .. "," ..
		"2=" .. core.formspec_escape(defaulttexturedir .. "server_flags_pvp.png") .. "," ..
		"align=inline,padding=0.25,width=1.5;" ..
		"color,align=inline,span=1;" ..
		"text,align=inline,padding=1]"
end

--------------------------------------------------------------------------------
-- "lantern" layout: the classic server table and fields, arranged like the
-- other Lantern screens (heading, filter pills, glass list, detail card).

local function lantern_server_rows(tabdata, servers)
	local C = lantern.colors
	local dividers = {
		fav = "5," .. C.amber_light .. "," .. fgettext("Favorites") .. ",,,0,0,,",
		public = "6," .. C.cyan_light .. "," .. fgettext("Public Servers") .. ",,,0,0,,",
		incompatible = "7," .. mt_color_grey .. "," .. fgettext("Incompatible Servers") .. ",,,0,0,,"
	}
	local order = tabdata.lantern_filter == "fav" and {"fav"} or {"fav", "public", "incompatible"}

	tabdata.lookup = {}
	local rows = {}
	for _, section in ipairs(order) do
		local section_servers = servers[section]
		if next(section_servers) ~= nil then
			rows[#rows + 1] = dividers[section]
			for _, server in ipairs(section_servers) do
				tabdata.lookup[#rows + 1] = server
				rows[#rows + 1] = render_serverlist_row(server)
			end
		end
	end
	return rows
end

local function get_formspec_lantern(tabview, tabdata, table_columns)
	local g = tabview.lantern
	local C = lantern.colors
	local fs = {}
	local function add(...)
		for i = 1, select("#", ...) do
			fs[#fs + 1] = select(i, ...)
		end
	end
	local function small_label(x, y, text, color)
		add(("style_type[label;font_size=*0.85;textcolor=%s]label[%f,%f;%s]style_type[label;font_size=;textcolor=]")
				:format(color or C.dim, x, y, text))
	end

	local lh = lantern.line_height(g.px, 0.5)
	local function dp(v) return lantern.dp(v, g.px) end
	local servers = get_sorted_servers()

	-- Header and filter pills
	add(lantern.heading(g.x, g.y + 0.4, fgettext("Join a server"), 2.0))
	local fav_label = fgettext_ne("Favorites") .. " · " .. #servers.fav
	local pills = {
		{ "lantern_filter_all", fgettext_ne("All servers"), tabdata.lantern_filter ~= "fav" },
		{ "lantern_filter_fav", fav_label, tabdata.lantern_filter == "fav" },
	}
	local pw = {}
	local total = 0
	for i, p in ipairs(pills) do
		pw[i] = lantern.text_width(p[2], g.px, 0.9) + dp(28)
		total = total + pw[i] + dp(8)
	end
	local px_ = g.x + g.w - total + dp(8)
	local ph = dp(30)
	for i, p in ipairs(pills) do
		add(lantern.button_style(p[1], p[3] and "pill_selected" or "pill",
				p[3] and "font=bold;font_size=*0.9" or "font_size=*0.9"),
			("button[%f,%f;%f,%f;%s;%s]"):format(px_, g.y + dp(6), pw[i], ph, p[1],
				core.formspec_escape(p[2])))
		px_ = px_ + pw[i] + dp(8)
	end

	-- Geometry
	local DW = math.max(dp(360), math.min(dp(400), g.w * 0.32))
	local LW = g.w - DW - dp(20)
	local dx = g.x + LW + dp(20)
	local top = g.y + dp(64)

	-- Search row
	local sh = dp(34)
	add(lantern.panel(g.x, top, LW - sh - dp(8), sh, "lantern_glass.png"),
		("style[te_search;border=false;textcolor=%s]"):format(C.text),
		("field[%f,%f;%f,%f;te_search;;%s]"):format(g.x + dp(8), top, LW - sh - dp(8) - dp(72), sh,
				core.formspec_escape(tabdata.search_for)),
		"tooltip[te_search;" .. core.formspec_escape(table.concat({
				fgettext("Possible filters"),
				"game:<name>",
				"mod:<name>",
				"player:<name>",
				"sort:[-](name|relevance|players|mods|uptime|ping|lag)",
		}, "\n")) .. "]",
		"field_enter_after_edit[te_search;true]",
		"style[btn_mp_search,btn_mp_clear;border=false;bgimg=;padding=4]",
		("image_button[%f,%f;%f,%f;%s;btn_mp_search;]"):format(g.x + LW - sh - dp(8) - dp(64),
				top + dp(5), dp(24), dp(24), lantern.tex("search.png")),
		("image_button[%f,%f;%f,%f;%s;btn_mp_clear;]"):format(g.x + LW - sh - dp(8) - dp(34),
				top + dp(5), dp(24), dp(24), lantern.tex("clear.png")),
		lantern.button_style("btn_mp_refresh", "secondary"),
		("button[%f,%f;%f,%f;btn_mp_refresh;]"):format(g.x + LW - sh, top, sh, sh),
		("image[%f,%f;%f,%f;%s]"):format(g.x + LW - sh + dp(8), top + dp(8), dp(18), dp(18),
				lantern.tex("refresh.png")),
		"tooltip[btn_mp_clear;" .. fgettext("Clear") .. "]",
		"tooltip[btn_mp_search;" .. fgettext("Search") .. "]",
		"tooltip[btn_mp_refresh;" .. fgettext("Refresh") .. "]")

	-- Server table
	local ly = top + sh + dp(10)
	local list_h = g.y + g.h - ly
	add(lantern.panel(g.x, ly, LW, list_h, "lantern_glass.png"),
		"tableoptions[background=#00000000;border=false;highlight=#F2A54140;highlight_text=#FFFFFF]",
		table_columns,
		("table[%f,%f;%f,%f;servers;"):format(g.x + dp(10), ly + dp(10), LW - dp(20), list_h - dp(20)))

	local rows = lantern_server_rows(tabdata, servers)
	add(table.concat(rows, ","))

	local selected_server = find_selected_server()
	local selected_row_idx = 0
	if selected_server then
		for i, server in pairs(tabdata.lookup) do
			if selected_server.address == server.address and
					selected_server.port == server.port then
				selected_row_idx = i
				break
			end
		end
	end
	add(";", tostring(selected_row_idx), "]")
	if #rows == 0 then
		small_label(g.x + 0.4, ly + 0.5, tabdata.lantern_filter == "fav" and
				fgettext("No favorites yet. Join a server to add it here.") or
				fgettext("No servers found. Check your connection and refresh."), C.muted)
	end

	-- Detail card
	local dy = top
	local dh = g.y + g.h - dy
	add(lantern.panel(dx, dy, DW, dh))
	local ix, iw = dx + dp(22), DW - dp(44)
	local y = dy + dp(22) + lh * 0.5

	-- bottom part: address, name/password, buttons
	local fh = dp(34)
	local bh = dp(34)
	local by = dy + dh - dp(22) - bh
	local pw_y = by - dp(24) - fh
	local np_y = pw_y - lh * 1.4 - fh
	local ad_y = np_y - lh * 1.4 - fh

	if selected_server then
		add(lantern.caption(ix, y, fgettext("SELECTED SERVER")))
		-- icon buttons, right aligned
		local icons = {}
		if selected_server.url then
			icons[#icons + 1] = { "btn_server_url", "server_url.png", fgettext("Open server website") }
		end
		local mods = selected_server.mods
		if mods and #mods > 0 then
			local tooltip = ""
			if selected_server.gameid then
				tooltip = fgettext("Game: $1", selected_server.gameid) .. "\n"
			end
			icons[#icons + 1] = { "btn_view_mods", "server_view_mods.png",
					tooltip .. fgettext("Number of mods: $1", #mods) }
		end
		local clients_list = selected_server.clients_list
		if clients_list and #clients_list > 0 then
			table.sort(clients_list, function(a, b) return a:lower() < b:lower() end)
			local shown = table.concat(clients_list, "\n", 1, math.min(5, #clients_list))
			icons[#icons + 1] = { "btn_view_clients", "server_view_clients.png",
					fgettext("Players:\n$1", shown) .. (#clients_list > 5 and "\n..." or "") }
		end
		if is_selected_fav() then
			icons[#icons + 1] = { "btn_delete_favorite", "server_favorite_delete.png", fgettext("Remove favorite") }
		else
			icons[#icons + 1] = { "btn_add_favorite", "server_favorite.png", fgettext("Add favorite") }
		end
		local ib = dp(30)
		local bx = dx + DW - dp(22) - #icons * (ib + dp(6)) + dp(6)
		for _, ic in ipairs(icons) do
			add(lantern.button_style(ic[1], "secondary"),
				("button[%f,%f;%f,%f;%s;]"):format(bx, dy + dp(16), ib, ib, ic[1]),
				("image[%f,%f;%f,%f;%s]"):format(bx + dp(7), dy + dp(23), dp(16), dp(16), lantern.tex(ic[2])),
				("tooltip[%s;%s]"):format(ic[1], ic[3]))
			bx = bx + ib + dp(6)
		end

		local name = selected_server.name or selected_server.address or ""
		name = name:trim()
		if #name > 40 then
			name = name:sub(1, 38) .. "…"
		end
		y = y + lh * 1.5
		add(lantern.heading(ix, y, core.formspec_escape(name), 1.35))
		y = y + lh * 1.0

		-- Facts
		local facts = {}
		if selected_server.gameid then
			facts[#facts + 1] = { fgettext("Game"), core.formspec_escape(selected_server.gameid) }
		end
		if selected_server.clients and selected_server.clients_max then
			facts[#facts + 1] = { fgettext("Players"), selected_server.clients .. " / " .. selected_server.clients_max }
		end
		if selected_server.ping then
			facts[#facts + 1] = { fgettext("Ping"), math.floor(selected_server.ping * 1000 + 0.5) .. " ms" }
		end
		if selected_server.proto_min then
			local compat = is_server_protocol_compat(selected_server.proto_min, selected_server.proto_max)
			facts[#facts + 1] = { fgettext("Version"),
				core.colorize(compat and C.cyan_light or C.amber,
					core.formspec_escape(selected_server.version or "?") .. " · " ..
					(compat and fgettext("compatible") or fgettext("incompatible"))) }
		end
		local facts_h = #facts * lh * 1.0
		local desc_top = y + 0.15
		local desc_h = ad_y - lh * 1.1 - 0.3 - facts_h - desc_top
		if selected_server.description and selected_server.description ~= "" and desc_h > 0.6 then
			add(("box[%f,%f;%f,%f;#00000055]"):format(ix, desc_top, iw, desc_h),
				("style[mp_desc;border=false;textcolor=%s]"):format(C.nav_text),
				("textarea[%f,%f;%f,%f;mp_desc;;%s]"):format(ix + 0.1, desc_top + 0.05, iw - 0.2, desc_h - 0.1,
					core.formspec_escape(selected_server.description)))
		end
		local fy = desc_top + math.max(desc_h, 0) + 0.2 + lh * 0.5
		for _, f in ipairs(facts) do
			small_label(ix, fy, f[1], C.muted)
			add(("label[%f,%f;%s]"):format(ix + 2.0, fy, f[2]))
			fy = fy + lh * 1.0
		end
	else
		add(lantern.caption(ix, y, fgettext("NO SERVER SELECTED")))
		y = y + lh * 1.6
		add(("style_type[label;textcolor=%s]label[%f,%f;%s]style_type[label;textcolor=]"):format(
				C.muted, ix, y, fgettext("Pick a server, or type an address below.")))
	end

	-- Address / port
	add(("box[%f,%f;%f,0.02;#FFFFFF14]"):format(ix, ad_y - lh * 1.1 - 0.15, iw),
		("field[%f,%f;%f,%f;te_address;%s;%s]"):format(ix, ad_y, iw - dp(106), fh,
			-- TRANSLATORS: Network address
			fgettext("Address"), core.formspec_escape(core.settings:get("address"))),
		("field[%f,%f;%f,%f;te_port;%s;%s]"):format(ix + iw - dp(96), ad_y, dp(96), fh,
			-- TRANSLATORS: Network port
			fgettext("Port"), core.formspec_escape(core.settings:get("remote_port"))),
		("field[%f,%f;%f,%f;te_name;%s;%s]"):format(ix, np_y, iw, fh,
			fgettext("Name"), core.formspec_escape(core.settings:get("name"))),
		("pwdfield[%f,%f;%f,%f;te_pwd;%s]"):format(ix, pw_y, iw, fh,
			fgettext("Password")))

	-- Buttons (right aligned, natural width)
	local split = core.settings:get_bool("enable_split_login_register")
	local join_label = split and fgettext_ne("Login") or fgettext_ne("Join")
	local jw = lantern.text_width(join_label, g.px) + dp(48)
	local jx = ix + iw - jw
	add(lantern.button_style("btn_mp_login", "primary", "font=bold"),
		("button[%f,%f;%f,%f;btn_mp_login;%s]"):format(jx, by, jw, bh, core.formspec_escape(join_label)))
	if split then
		local rl = fgettext_ne("Register")
		local rw = lantern.text_width(rl, g.px) + dp(32)
		add(lantern.button_style("btn_mp_register", "secondary"),
			("button[%f,%f;%f,%f;btn_mp_register;%s]"):format(jx - dp(10) - rw, by, rw, bh,
				core.formspec_escape(rl)))
	end

	return table.concat(fs)
end

local function get_formspec(tabview, name, tabdata)
	-- Update the cached supported proto info,
	-- it may have changed after a change by the settings menu.
	common_update_cached_supp_proto()

	if not tabdata.search_for then
		tabdata.search_for = ""
	end

	if tabview.lantern then
		return get_formspec_lantern(tabview, tabdata, get_table_columns())
	end

	local retval =
		-- Search
		"field[0.25,0.25;7,0.75;te_search;;" .. core.formspec_escape(tabdata.search_for) .. "]" ..
		"tooltip[te_search;" .. core.formspec_escape(table.concat({
				fgettext("Possible filters"),
				"game:<name>",
				"mod:<name>",
				"player:<name>",
				"sort:[-](name|relevance|players|mods|uptime|ping|lag)",
		}, "\n")) .. "]" ..
		"field_enter_after_edit[te_search;true]" ..
		"container[7.25,0.25]" ..
		"image_button[0,0;0.75,0.75;" .. core.formspec_escape(defaulttexturedir .. "search.png") .. ";btn_mp_search;]" ..
		"image_button[0.75,0;0.75,0.75;" .. core.formspec_escape(defaulttexturedir .. "clear.png") .. ";btn_mp_clear;]" ..
		"image_button[1.5,0;0.75,0.75;" .. core.formspec_escape(defaulttexturedir .. "refresh.png") .. ";btn_mp_refresh;]" ..
		"tooltip[btn_mp_clear;" .. fgettext("Clear") .. "]" ..
		"tooltip[btn_mp_search;" .. fgettext("Search") .. "]" ..
		-- TRANSLATORS: As in 'reload'/'check again'
		"tooltip[btn_mp_refresh;" .. fgettext("Refresh") .. "]" ..
		"container_end[]" ..

		"container[9.75,0]" ..
		"box[0,0;5.75,7.1;" .. (lantern.enabled() and "#FFFFFF0F" or "#666666") .. "]" ..

		-- TRANSLATORS: Network address
		"label[0.25,0.35;" .. fgettext("Address") .. "]" ..
		-- TRANSLATORS: Network port
		"label[4.25,0.35;" .. fgettext("Port") .. "]" ..
		"field[0.25,0.5;4,0.75;te_address;;" ..
			core.formspec_escape(core.settings:get("address")) .. "]" ..
		"field[4.25,0.5;1.25,0.75;te_port;;" ..
			core.formspec_escape(core.settings:get("remote_port")) .. "]" ..

		-- Description Background
		"label[0.25,1.6;" .. fgettext("Server Description") .. "]" ..
		"box[0.25,1.85;5.25,2.7;" .. (lantern.enabled() and "#00000066" or "#999999") .. "]"..

		-- Name / Password
		"container[0,4.8]" ..
		"label[0.25,0;" .. fgettext("Name") .. "]" ..
		"label[2.875,0;" .. fgettext("Password") .. "]" ..
		"field[0.25,0.2;2.625,0.75;te_name;;" .. core.formspec_escape(core.settings:get("name")) .. "]" ..
		"pwdfield[2.875,0.2;2.625,0.75;te_pwd;]" ..
		"container_end[]"

	-- Connect
	if core.settings:get_bool("enable_split_login_register") then
		-- TRANSLATORS: Register an account on a server
		retval = retval .. "button[0.25,6;2.5,0.75;btn_mp_register;" .. fgettext("Register") .. "]"
	end
	-- TRANSLATORS: Login to server
	retval = retval .. "button[3,6;2.5,0.75;btn_mp_login;" .. fgettext("Login") .. "]"

	local selected_server = find_selected_server()

	if selected_server then
		if selected_server.description then
			retval = retval .. "textarea[0.25,1.85;5.25,2.7;;;" ..
				core.formspec_escape(selected_server.description) .. "]"
		end

		-- URL button
		if selected_server.url then
			retval = retval .. "tooltip[btn_server_url;" .. fgettext("Open server website") .. "]"
			retval = retval .. "style[btn_server_url;padding=6]"
			retval = retval .. "image_button[3.5,1.3;0.5,0.5;" ..
				core.formspec_escape(defaulttexturedir .. "server_url.png") .. ";btn_server_url;]"
		else
			retval = retval .. "image[3.6,1.4;0.3,0.3;" .. core.formspec_escape(defaulttexturedir ..
				"server_url_unavailable.png") .. "]"
		end

		-- Mods button
		local mods = selected_server.mods
		if mods and #mods > 0 then
			local tooltip = ""
			if selected_server.gameid then
				tooltip = fgettext("Game: $1", selected_server.gameid) .. "\n"
			end
			tooltip = tooltip .. fgettext("Number of mods: $1", #mods)

			retval = retval ..
				"tooltip[btn_view_mods;" .. tooltip .. "]" ..
				"style[btn_view_mods;padding=6]" ..
				"image_button[4,1.3;0.5,0.5;" .. core.formspec_escape(defaulttexturedir ..
				"server_view_mods.png") .. ";btn_view_mods;]"
		else
			retval = retval .. "image[4.1,1.4;0.3,0.3;" .. core.formspec_escape(defaulttexturedir ..
				"server_view_mods_unavailable.png") .. "]"
		end

		-- Clients list button
		local clients_list = selected_server.clients_list
		local can_view_clients_list = clients_list and #clients_list > 0
		if can_view_clients_list then
			table.sort(clients_list, function(a, b)
				return a:lower() < b:lower()
			end)
			local max_clients = 5
			if #clients_list > max_clients then
				retval = retval .. "tooltip[btn_view_clients;" ..
						-- TRANSLATORS: $1 is a list of players
						fgettext("Players:\n$1", table.concat(clients_list, "\n", 1, max_clients)) .. "\n..." .. "]"
			else
				retval = retval .. "tooltip[btn_view_clients;" ..
						fgettext("Players:\n$1", table.concat(clients_list, "\n")) .. "]"
			end
			retval = retval .. "style[btn_view_clients;padding=6]"
			retval = retval .. "image_button[4.5,1.3;0.5,0.5;" .. core.formspec_escape(defaulttexturedir ..
				"server_view_clients.png") .. ";btn_view_clients;]"
		else
			retval = retval .. "image[4.6,1.4;0.3,0.3;" .. core.formspec_escape(defaulttexturedir ..
				"server_view_clients_unavailable.png") .. "]"
		end

		-- Favorites toggle button
		if is_selected_fav() then
			retval = retval .. "tooltip[btn_delete_favorite;" .. fgettext("Remove favorite") .. "]"
			retval = retval .. "style[btn_delete_favorite;padding=6]"
			retval = retval .. "image_button[5,1.3;0.5,0.5;" ..
				core.formspec_escape(defaulttexturedir .. "server_favorite_delete.png") .. ";btn_delete_favorite;]"
		else
			retval = retval .. "tooltip[btn_add_favorite;" .. fgettext("Add favorite") .. "]"
			retval = retval .. "style[btn_add_favorite;padding=6]"
			retval = retval .. "image_button[5,1.3;0.5,0.5;" ..
				core.formspec_escape(defaulttexturedir .. "server_favorite.png") .. ";btn_add_favorite;]"
		end
	end

	retval = retval .. "container_end[]"

	-- Table
	retval = retval .. get_table_columns() ..
		"table[0.25,1;9.25,5.8;servers;"

	local servers = get_sorted_servers()

	local dividers = {
		fav = "5,#ffff00," .. fgettext("Favorites") .. ",,,0,0,,",
		public = "6,#4bdd42," .. fgettext("Public Servers") .. ",,,0,0,,",
		incompatible = "7,"..mt_color_grey.."," .. fgettext("Incompatible Servers") .. ",,,0,0,,"
	}
	local order = {"fav", "public", "incompatible"}

	tabdata.lookup = {} -- maps row number to server
	local rows = {}
	for _, section in ipairs(order) do
		local section_servers = servers[section]
		if next(section_servers) ~= nil then
			rows[#rows + 1] = dividers[section]
			for _, server in ipairs(section_servers) do
				tabdata.lookup[#rows + 1] = server
				rows[#rows + 1] = render_serverlist_row(server)
			end
		end
	end

	retval = retval .. table.concat(rows, ",")

	local selected_row_idx = 0
	if selected_server then
		for i, server in pairs(tabdata.lookup) do
			if selected_server.address == server.address and
					selected_server.port == server.port then
				selected_row_idx = i
				break
			end
		end
	end
	retval = retval .. ";" .. selected_row_idx .. "]"

	return retval
end

--------------------------------------------------------------------------------

local function parse_search_input(input)
	if not input:find("%S") then
		return -- Return nil if nothing to search for
	end

	-- Search is not case sensitive
	input = input:lower()

	local query = {keywords = {}, mods = {}, players = {}}

	-- Process quotation enclosed parts
	input = input:gsub('(%S?)"([^"]*)"(%S?)', function(before, match, after)
		if before == "" and after == "" then -- Also have be separated by spaces
			table.insert(query.keywords, match)
			return " "
		end
		return before..'"'..match..'"'..after
	end)

	-- Separate by space characters and handle special prefixes
	-- (words with special prefixes need an exact match and none of them can contain spaces)
	for word in input:gmatch("%S+") do
		local mod = word:match("^mod:(.*)")
		table.insert(query.mods, mod)
		local player = word:match("^player:(.*)")
		table.insert(query.players, player)
		local game = word:match("^game:(.*)")
		query.game = query.game or game
		local sort = word:match("^sort:(.*)")
		query.sort = query.sort or sort
		if not (mod or player or game or sort) then
			table.insert(query.keywords, word)
		end
	end

	return query
end

-- Prepares the server to be used for searching
local function uncapitalize_server(server)
	local function table_lower(t)
		local r = {}
		for i, s in ipairs(t or {}) do
			r[i] = s:lower()
		end
		return r
	end

	return {
		name = (server.name or ""):lower(),
		description = (server.description or ""):lower(),
		gameid = (server.gameid or ""):lower(),
		mods = table_lower(server.mods),
		clients_list = table_lower(server.clients_list),
	}
end

-- Returns false if the query does not match
-- otherwise returns a number to adjust the sorting priority
local function matches_query(server, query)
	-- Search is not case sensitive
	server = uncapitalize_server(server)

	-- Check if mods found
	for _, mod in ipairs(query.mods) do
		if table.indexof(server.mods, mod) < 0 then
			return false
		end
	end

	-- Check if players found
	for _, player in ipairs(query.players) do
		if table.indexof(server.clients_list, player) < 0 then
			return false
		end
	end

	-- Check if game matches
	if query.game and query.game ~= server.gameid then
		return false
	end

	-- Check if keyword found
	local name_matches = true
	local description_matches = true
	for _, keyword in ipairs(query.keywords) do
		name_matches = name_matches and server.name:find(keyword, 1, true)
		description_matches = description_matches and server.description:find(keyword, 1, true)
	end

	return name_matches and 50 or description_matches and 0
end

-- Sorts the serverlist depending on the query
local function sort_servers(servers, query)
	local sort_by = query.sort or "relevance"

	local reverse = false
	if string.sub(sort_by, 1, 1) == "-" then
		reverse = true
		sort_by = string.sub(sort_by, 2)
	end

	local get_compare_val
	if sort_by == "mods" then
		get_compare_val = function(v)
			return v.mods and #v.mods or 0
		end
	elseif sort_by == "lag" then
		get_compare_val = function(v)
			return v.lag or math.huge
		end
	else
		local sort_indices = {
			players = "clients",
			uptime = "uptime",
			name = "name",
			ping = "ping",
			relevance = "points",
		}
		get_compare_val = function(v)
			return v[sort_indices[sort_by] or "points"]
		end
	end

	-- For those lower is typically better
	local asc = {
		name = true,
		ping = true,
		lag = true,
	}

	table.sort(servers, function(a, b)
		if reverse == (asc[sort_by] or false) then
			return get_compare_val(a) > get_compare_val(b)
		else
			return get_compare_val(a) < get_compare_val(b)
		end
	end)
end

local function search_server_list(input, tabdata)
	menudata.search_result = nil
	if #serverlistmgr.servers < 2 then
		return
	end


	tabdata.pre_search_selection = tabdata.pre_search_selection or find_selected_server()

	-- setup the search query
	local query = parse_search_input(input)
	if not query then
		return
	end

	menudata.search_result = {}

	-- Search the serverlist
	local search_result = {}
	for i, server in ipairs(serverlistmgr.servers) do
		local match = matches_query(server, query)
		if match then
			server.points = #serverlistmgr.servers - i + match
			table.insert(search_result, server)
		end
	end

	if #search_result == 0 then
		return
	end

	local current_server = find_selected_server()

	sort_servers(search_result, query)
	menudata.search_result = search_result

	-- Keep current selection if it's in search results
	if current_server then
	    for _, server in ipairs(search_result) do
			if server.address == current_server.address and
					server.port == current_server.port then
				return
			end
		end
	end

	-- Find first compatible server (favorite or public)
	for _, server in ipairs(search_result) do
		if is_server_protocol_compat(server.proto_min, server.proto_max) then
			set_selected_server(server)
			return
		end
	end
	-- If no compatible server found, clear selection
	set_selected_server(nil)
end

local function main_button_handler(tabview, fields, name, tabdata)
	if fields.te_name then
		gamedata.playername = fields.te_name
		core.settings:set("name", fields.te_name)
	end

	if fields.servers then
		local event = core.explode_table_event(fields.servers)
		local server = tabdata.lookup[event.row]

		if server then
			if event.type == "DCL" then
				if not is_server_protocol_compat_or_error(
							server.proto_min, server.proto_max) then
					return true
				end

				gamedata.mode       = "join"
				gamedata.address    = server.address
				gamedata.port       = server.port
				gamedata.playername = fields.te_name
				gamedata.selected_world = 0

				if fields.te_pwd then
					gamedata.password = fields.te_pwd
				end

				if gamedata.address and gamedata.port then
					set_selected_server(server)
					core.start()
				end
				return true
			end
			if event.type == "CHG" then
				set_selected_server(server)
				tabdata.pre_search_selection = nil
				return true
			end
		end
	end

	if fields.lantern_filter_all or fields.lantern_filter_fav then
		tabdata.lantern_filter = fields.lantern_filter_fav and "fav" or nil
		if tabdata.lantern_filter == "fav" and not is_selected_fav() then
			-- keep the highlighted row and the selection in step
			set_selected_server(get_sorted_servers().fav[1])
		end
		return true
	end

	if fields.btn_add_favorite then
		serverlistmgr.add_favorite(find_selected_server())
		return true
	end

	if fields.btn_delete_favorite then
		local idx = core.get_table_index("servers")
		if not idx then return end

		serverlistmgr.delete_favorite(tabdata.lookup[idx])
		set_selected_server(tabdata.lookup[idx+1])
		return true
	end

	if fields.btn_server_url then
		core.open_url_dialog(find_selected_server().url)
		return true
	end

	if fields.btn_view_clients then
		local dlg = create_clientslist_dialog(find_selected_server())
		dlg:set_parent(tabview)
		tabview:hide()
		dlg:show()
		return true
	end

	if fields.btn_view_mods then
		local dlg = create_server_list_mods_dialog(find_selected_server())
		dlg:set_parent(tabview)
		tabview:hide()
		dlg:show()
		return true
	end

	if fields.btn_mp_clear then
		tabdata.search_for = ""
		menudata.search_result = nil
		if tabdata.pre_search_selection then
			set_selected_server(tabdata.pre_search_selection)
			tabdata.pre_search_selection = nil
		end
		return true
	end

	if fields.btn_mp_search or fields.key_enter_field == "te_search" then
		tabdata.search_for = fields.te_search
		search_server_list(fields.te_search, tabdata)
		return true
	end

	if fields.btn_mp_refresh then
		serverlistmgr.sync()
		return true
	end

	local host_filled = (fields.te_address ~= "") and fields.te_port:match("^%s*[1-9][0-9]*%s*$")
	local te_port_number = tonumber(fields.te_port)

	if (fields.btn_mp_login or fields.key_enter) and host_filled then
		gamedata.mode       = "join"
		gamedata.playername = fields.te_name
		gamedata.password   = fields.te_pwd
		gamedata.address    = fields.te_address
		gamedata.port       = te_port_number

		local enable_split_login_register = core.settings:get_bool("enable_split_login_register")
		gamedata.allow_login_or_register = enable_split_login_register and "login" or "any"
		gamedata.selected_world = 0

		local idx = core.get_table_index("servers")
		local server = idx and tabdata.lookup[idx]

		if server and server.address == gamedata.address and
				server.port == gamedata.port then

			serverlistmgr.add_favorite(server)

			if not is_server_protocol_compat_or_error(
						server.proto_min, server.proto_max) then
				return true
			end
		else
			serverlistmgr.add_favorite({
				address = gamedata.address,
				port = gamedata.port,
			})
		end

		core.settings:set("address",     gamedata.address)
		core.settings:set("remote_port", gamedata.port)

		core.start()
		return true
	end

	if fields.btn_mp_register and host_filled then
		local idx = core.get_table_index("servers")
		local server = idx and tabdata.lookup[idx]
		if server and (server.address ~= fields.te_address or server.port ~= te_port_number) then
			server = nil
		end

		if server and not is_server_protocol_compat_or_error(
					server.proto_min, server.proto_max) then
			return true
		end

		local dlg = create_register_dialog(fields.te_address, te_port_number, server)
		dlg:set_parent(tabview)
		tabview:hide()
		dlg:show()
		return true
	end

	return false
end

local function on_change(type)
	if type == "ENTER" then
		mm_game_theme.set_engine()
		serverlistmgr.sync()
	end
end

return {
	name = "online",
	caption = fgettext("Join Game"),
	cbf_formspec = get_formspec,
	cbf_button_handler = main_button_handler,
	on_change = on_change,
	lantern_layout = true,
}
