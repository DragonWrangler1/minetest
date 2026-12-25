-- Luanti
-- Copyright (C) 2013 sapier
-- SPDX-License-Identifier: LGPL-2.1-or-later


local function prepare_credits(dest, source)
	local string = table.concat(source, "\n") .. "\n"

	string = core.hypertext_escape(string)
	string = string:gsub("%[.-%]", "<gray>%1</gray>")

	table.insert(dest, string)
end

local function get_credits()
	local f = assert(io.open(core.get_mainmenu_path() .. "/credits.json"))
	local json = core.parse_json(f:read("*all"))
	f:close()
	return json
end

local function get_renderer_info()
	local ret = {}

	-- OpenGL version, stripped to just the important part
	local s1 = core.get_active_renderer()
	if s1:sub(1, 7) == "OpenGL " then
		s1 = s1:sub(8)
	end
	local m = s1:match("^[%d.]+")
	if not m then
		m = s1:match("^ES [%d.]+")
	end
	ret[#ret+1] = m or s1
	-- video driver
	ret[#ret+1] = core.get_active_driver():lower()
	-- irrlicht device
	ret[#ret+1] = core.get_active_irrlicht_device():upper()

	return table.concat(ret, " / ")
end


local function strip_email(list)
	local out = {}
	for _, line in ipairs(list or {}) do
		out[#out + 1] = (line:gsub("%s*<[^>]*@[^>]*>", ""))
	end
	return out
end

local function get_formspec_lantern(tabview)
	local g = tabview.lantern
	local C = lantern.colors
	local function dp(v) return lantern.dp(v, g.px) end
	local lh = lantern.line_height(g.px, 0.5)
	local bh = dp(34)
	local version = core.get_version()
	local fs = {}
	local function add(...)
		for i = 1, select("#", ...) do
			fs[#fs + 1] = select(i, ...)
		end
	end

	add(lantern.heading(g.x, g.y + 0.4, fgettext("About"), 2.0))

	-- Brand card
	local cy = g.y + dp(64)
	local ch = math.max(dp(170), lh * 6.5)
	add(lantern.panel(g.x, cy, g.w, ch))
	local ls = math.min(dp(104), ch - dp(48))
	add(("image[%f,%f;%f,%f;%s]"):format(g.x + dp(32), cy + (ch - ls) / 2, ls, ls,
			core.formspec_escape(defaulttexturedir .. "logo.png")))
	local tx = g.x + dp(32) + ls + dp(32)
	local ty = cy + dp(28) + lh * 0.6
	add(("style_type[label;font=bold;font_size=*2.0;textcolor=%s]label[%f,%f;%s]"):format(C.text, tx, ty,
			"M I N E T E S T"),
		("style_type[label;font=bold;font_size=*0.85;textcolor=%s]label[%f,%f;%s]"):format(C.amber, tx + dp(2),
			ty + lh * 1.2, "R E M A S T E R E D"),
		("style_type[label;font=;font_size=*0.95;textcolor=%s]label[%f,%f;%s]"):format(C.muted, tx,
			ty + lh * 2.4, fgettext("Version $1  ·  a community remaster built on the Luanti engine",
				version.hash or version.string)),
		("style_type[label;font=;font_size=*0.8;textcolor=%s]label[%f,%f;%s]"):format(C.dim, tx,
			ty + lh * 3.4, fgettext("Active renderer: $1", core.formspec_escape(get_renderer_info()))),
		"style_type[label;font=;font_size=;textcolor=]")

	-- Link buttons, right side
	local bw = dp(190)
	local bx = g.x + g.w - dp(28) - bw
	local by = cy + (ch - 3 * bh - 2 * dp(8)) / 2
	add(lantern.button_style("about_source,userdata,share_debug,about_luanti", "secondary"),
		("button_url[%f,%f;%f,%f;about_source;%s;%s]"):format(bx, by, bw, bh, fgettext("Source code"),
			"https://github.com/DragonWrangler1/minetest"))
	by = by + bh + dp(8)
	if PLATFORM == "Android" then
		add(("button[%f,%f;%f,%f;share_debug;%s]"):format(bx, by, bw, bh, fgettext("Share debug log")))
	else
		add(("button[%f,%f;%f,%f;userdata;%s]"):format(bx, by, bw, bh, fgettext("User data folder")),
			"tooltip[userdata;" .. fgettext("Opens the directory that contains user-provided worlds, games, mods,\n" ..
				"and texture packs in a file manager / explorer.") .. "]")
	end
	by = by + bh + dp(8)
	add(("button_url[%f,%f;%f,%f;about_luanti;%s;%s]"):format(bx, by, bw, bh, fgettext("Luanti website"),
			"https://www.luanti.org/"))

	-- Credit columns
	local credits = get_credits()
	local cols = {
		{ fgettext_ne("LUANTI CORE DEVELOPERS"), C.cyan, { credits.core_developers } },
		{ fgettext_ne("CORE TEAM"), C.amber, { credits.core_team, credits.previous_core_developers },
			{ nil, fgettext_ne("Previous core developers") } },
		{ fgettext_ne("CONTRIBUTORS"), C.muted, { credits.contributors, credits.previous_contributors },
			{ nil, fgettext_ne("Previous contributors") } },
	}
	local foot_h = lh * 1.2
	local gy = cy + ch + dp(16)
	local gh = g.y + g.h - gy - foot_h - dp(8)
	local gap = dp(16)
	local cw = (g.w - 2 * gap) / 3
	for i, col in ipairs(cols) do
		local x = g.x + (i - 1) * (cw + gap)
		add(lantern.panel(x, gy, cw, gh, "lantern_glass.png"))
		local ht = { ("<global color=%s size=15><tag name=h color=%s size=12><tag name=gray color=#8E8A82>"):format(
				C.text, col[2]) }
		ht[#ht + 1] = "<h><b>" .. core.hypertext_escape(col[1]) .. "</b></h>\n"
		for j, list in ipairs(col[3]) do
			if col[4] and col[4][j] then
				ht[#ht + 1] = "\n<h><b>" .. core.hypertext_escape(col[4][j]:upper()) .. "</b></h>\n"
			end
			prepare_credits(ht, strip_email(list))
		end
		add(("hypertext[%f,%f;%f,%f;credits_%d;%s]"):format(x + dp(18), gy + dp(14), cw - dp(28), gh - dp(24),
				i, core.formspec_escape(table.concat(ht))))
	end

	add(("style_type[label;font_size=*0.8;textcolor=%s]label[%f,%f;%s]style_type[label;font_size=;textcolor=]"):format(
			C.dim, g.x, g.y + g.h - foot_h / 2,
			fgettext("Minetest - Remastered is a fork of Luanti (formerly Minetest), © its contributors, LGPL-2.1-or-later.")))

	return table.concat(fs)
end

return {
	name = "about",
	lantern_layout = true,
	caption = fgettext("About"),

	cbf_formspec = function(tabview, name, tabdata)
		if tabview.lantern then
			return get_formspec_lantern(tabview)
		end
		local logofile = defaulttexturedir .. "logo.png"
		local version = core.get_version()

		local hypertext = {
			lantern.enabled() and "<tag name=heading color=#F2A541>" or "<tag name=heading color=#ff0>",
			"<tag name=gray color=#aaa>",
		}

		local credits = get_credits()

		table.insert_all(hypertext, {
			"<heading>", fgettext_ne("Core Developers"), "</heading>\n",
		})
		prepare_credits(hypertext, credits.core_developers)
		table.insert_all(hypertext, {
			"\n",
			"<heading>", fgettext_ne("Core Team"), "</heading>\n",
		})
		prepare_credits(hypertext, credits.core_team)
		table.insert_all(hypertext, {
			"\n",
			"<heading>", fgettext_ne("Active Contributors"), "</heading>\n",
		})
		prepare_credits(hypertext, credits.contributors)
		table.insert_all(hypertext, {
			"\n",
			"<heading>", fgettext_ne("Previous Core Developers"), "</heading>\n",
		})
		prepare_credits(hypertext, credits.previous_core_developers)
		table.insert_all(hypertext, {
			"\n",
			"<heading>", fgettext_ne("Previous Contributors"), "</heading>\n",
		})
		prepare_credits(hypertext, credits.previous_contributors)

		hypertext = table.concat(hypertext):sub(1, -2)

		local fs = {
			"image[1,0.5;3.4,3.4;", core.formspec_escape(logofile), "]",
			"style_type[label;valign=center;halign=center;font=mono,bold;font_size=*1.1]",
			"label[0.1,4;5.4,0.6;",
			core.formspec_escape((version.display_name or version.project) .. " " .. version.string), "]",
			"style_type[button_url;border=false;textcolor=#4cd9f9]",
			"button_url[1.5,4.6;2.5,0.5;homepage;luanti.org;https://www.luanti.org/]"
		}

		if PLATFORM == "Android" then
			fs[#fs+1] = "button[0.5,5.1;4.5,0.8;share_debug;" .. fgettext("Share debug log") .. "]"
		else
			fs[#fs+1] = "tooltip[userdata;" ..
					fgettext("Opens the directory that contains user-provided worlds, games, mods,\n" ..
							"and texture packs in a file manager / explorer.") .. "]"
			fs[#fs+1] = "button[0.5,5.1;4.5,0.8;userdata;" .. fgettext("Open User Data Directory") .. "]"
		end

		local active_renderer_info = fgettext("Active renderer:") .. "\n" ..
			core.formspec_escape(get_renderer_info())
		table.insert_all(fs, {
			"style_type[textarea;valign=center;halign=center;font_size=*0.9]",
			"textarea[0.1,6;5.4,1;;", active_renderer_info, ";]",
			"hypertext[5.5,0.25;9.75,6.6;credits;", core.formspec_escape(hypertext), "]"
		})

		return table.concat(fs, "")
	end,

	cbf_button_handler = function(this, fields, name, tabdata)
		if fields.share_debug then
			local path = core.get_user_path() .. DIR_DELIM .. "debug.txt"
			core.share_file(path)
		end

		if fields.userdata then
			core.open_dir(core.get_user_path())
		end
	end,

	on_change = function(type)
		if type == "ENTER" then
			mm_game_theme.set_engine()
		end
	end,
}
