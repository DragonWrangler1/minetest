-- Luanti
-- SPDX-License-Identifier: LGPL-2.1-or-later

-- Helpers for the "lantern" UI theme (ui_theme setting), used by the main
-- menu and the in-game settings dialog.
-- Everything here only produces formspec strings; with ui_theme = classic
-- the menu uses its traditional layout.

lantern = {}

lantern.colors = {
	amber       = "#F2A541",
	amber_light = "#FFE2B8",
	cyan        = "#6FD3E0",
	cyan_light  = "#A8EBF3",
	text        = "#F3F1EC",
	nav_text    = "#E4E0D8",
	muted       = "#C9C5BC",
	dim         = "#B9B5AC",
	dark_text   = "#1C1306",
}

function lantern.enabled()
	return core.settings:get("ui_theme") ~= "classic"
end

function lantern.tex(name)
	return core.formspec_escape(defaulttexturedir .. name)
end

-- Geometry of a full-window formspec of at least min_w x min_h units.
-- Returns W, H and the size of one formspec unit in pixels. If the window is
-- too small, the formspec is made larger in units (keeping the window's
-- aspect ratio) so that it still fills the whole window when scaled down.
function lantern.get_screen(min_w, min_h)
	local info = core.get_window_info()
	local mw, mh = info.max_formspec_size.x, info.max_formspec_size.y
	local s = math.max(1, (min_w or 0) / mw, (min_h or 0) / mh)
	local W, H = mw * s, mh * s
	return W, H, info.size.y / H
end

-- Rough text width in formspec units (the engine font is not monospace,
-- so this is only used for pill sizes and padding).
function lantern.font_px()
	return (tonumber(core.settings:get("font_size")) or 16) *
			core.get_window_info().real_gui_scaling
end

function lantern.text_width(text, px, scale)
	local font_px = lantern.font_px() * (scale or 1)
	local len = core.utf8_len and core.utf8_len(text) or #text
	return len * font_px * 0.56 / px
end

-- Convert a size in (unscaled) design pixels to formspec units, so that
-- buttons and rows keep the same pixel size as the text at any window size.
function lantern.dp(v, px)
	return v * core.get_window_info().real_gui_scaling / px
end

-- Height of a line of text in formspec units (at least `min`)
function lantern.line_height(px, min)
	return math.max(min or 0.4, lantern.font_px() * 1.5 / px)
end

-- 9-sliced glass panel
function lantern.panel(x, y, w, h, texture)
	return ("image[%f,%f;%f,%f;%s;16]"):format(x, y, w, h,
			lantern.tex(texture or "lantern_panel.png"))
end

local button_kinds = {
	-- default, hovered, pressed, textcolor, middle
	primary   = {"lantern_button_primary.png", "lantern_button_primary_hovered.png",
			"lantern_button_pressed.png", "#1C1306", 10},
	light     = {"lantern_button_light.png", "lantern_button_light_hovered.png",
			"lantern_button_pressed.png", "#121418", 10},
	secondary = {"lantern_button.png", "lantern_button_hovered.png",
			"lantern_button_pressed.png", "#F3F1EC", 10},
	pill      = {"lantern_pill.png", "lantern_pill_hovered.png",
			"lantern_pill_selected.png", "#E4E0D8", 15},
	pill_selected = {"lantern_pill_selected.png", "lantern_pill_selected.png",
			"lantern_pill_selected.png", "#FFE2B8", 15},
	nav       = {"", "lantern_nav_hovered.png", "lantern_nav_selected.png", "#E4E0D8", 10},
	nav_selected = {"lantern_nav_selected.png", "lantern_nav_selected.png",
			"lantern_nav_selected.png", "#FFE2B8", 10},
}

-- style[] elements for buttons. `names` is a comma separated list.
-- `extra` is appended to the default state (e.g. "font=bold").
-- `pad_left` (pixels) moves the label to the right (for halign=left).
function lantern.button_style(names, kind, extra, pad_left)
	local k = assert(button_kinds[kind], kind)
	-- bgimg_middle also pads the content; undo that so the label keeps
	-- the full button size (buttons can be smaller than the 9-slice margins)
	local m = k[5]
	local padding = ("padding=%d,%d,%d,%d"):format((pad_left or 0) - m, -m, m, m)
	extra = extra and (padding .. ";" .. extra) or padding
	local function img(t)
		if t == "" then
			return "bgimg="
		end
		return "bgimg=" .. lantern.tex(t) .. ";bgimg_middle=" .. k[5]
	end
	local function with_state(state)
		local sel = {}
		for _, n in ipairs(names:split(",")) do
			sel[#sel + 1] = n .. ":" .. state
		end
		return table.concat(sel, ",")
	end
	return table.concat({
		"style[", names, ";border=false;", img(k[1]), ";textcolor=", k[4],
				extra and (";" .. extra) or "", "]",
		"style[", with_state("hovered"), ";", img(k[2]), "]",
		"style[", with_state("pressed"), ";", img(k[3]), "]",
	})
end

-- Small uppercase caption, e.g. "CONTINUE"
function lantern.caption(x, y, text, color)
	return ("style_type[label;textcolor=%s;font_size=*0.85]label[%f,%f;%s]style_type[label;textcolor=;font_size=]")
			:format(color or lantern.colors.dim, x, y, text)
end

-- Large heading
function lantern.heading(x, y, text, scale)
	return ("style_type[label;font=bold;font_size=*%f]label[%f,%f;%s]style_type[label;font=;font_size=]")
			:format(scale or 1.8, x, y, text)
end

-- Full-screen background shade (darker on the left, like a vignette)
function lantern.shade()
	return "background[0,0;0,0;" .. lantern.tex("lantern_menu_shade.png") .. ";true]"
end

-- Thumbnail for a game: the game's menu overlay/background if it has one
function lantern.game_thumbnail(game)
	if not game then
		return nil
	end
	game.lantern_thumb = game.lantern_thumb or false
	if game.lantern_thumb == false then
		local dir = game.path .. DIR_DELIM .. "menu" .. DIR_DELIM
		local files = core.get_dir_list(game.path .. DIR_DELIM .. "menu", false) or {}
		local found = ""
		for _, name in ipairs({"overlay.png", "overlay.jpg", "background.png",
				"background.jpg", "overlay.1.png", "background.1.png"}) do
			if table.indexof(files, name) ~= -1 then
				found = dir .. name
				break
			end
		end
		game.lantern_thumb = found
	end
	return game.lantern_thumb ~= "" and game.lantern_thumb or nil
end

function lantern.game_header(game)
	if not game then
		return nil
	end
	local path = game.path .. DIR_DELIM .. "menu" .. DIR_DELIM .. "header.png"
	local files = core.get_dir_list(game.path .. DIR_DELIM .. "menu", false) or {}
	if table.indexof(files, "header.png") ~= -1 then
		return path
	end
	return nil
end
