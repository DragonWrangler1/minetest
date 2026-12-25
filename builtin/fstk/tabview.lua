-- Luanti
-- Copyright (C) 2014 sapier
-- SPDX-License-Identifier: LGPL-2.1-or-later


--------------------------------------------------------------------------------
-- A tabview implementation                                                   --
-- Usage:                                                                     --
-- tabview.create: returns initialized tabview raw element                    --
-- element.add(tab): add a tab declaration                                    --
-- element.handle_buttons()                                                   --
-- element.handle_events()                                                    --
-- element.getFormspec() returns formspec of tabview                          --
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
local function add_tab(self,tab)
	assert(tab.size == nil or (type(tab.size) == table and
			tab.size.x ~= nil and tab.size.y ~= nil))
	assert(tab.cbf_formspec ~= nil and type(tab.cbf_formspec) == "function")
	assert(tab.cbf_button_handler == nil or
			type(tab.cbf_button_handler) == "function")
	assert(tab.cbf_events == nil or type(tab.cbf_events) == "function")

	local newtab = {
		name = tab.name,
		caption = tab.caption,
		button_handler = tab.cbf_button_handler,
		event_handler = tab.cbf_events,
		get_formspec = tab.cbf_formspec,
		tabsize = tab.tabsize,
		formspec_version = tab.formspec_version or 6,
		on_change = tab.on_change,
		lantern_layout = tab.lantern_layout,
		tabdata = {},
	}

	self.tablist[#self.tablist + 1] = newtab

	if self.last_tab_index == #self.tablist then
		self.current_tab = tab.name
		if tab.on_activate ~= nil then
			tab.on_activate(nil,tab.name)
		end
	end
end

--------------------------------------------------------------------------------
-- "lantern" layout: full-window formspec with a vertical navigation on the
-- left (tabs + end button) and the tab's content on the right.
-- Tabs can read `tabview.lantern` (geometry of the content area) to render
-- a layout of their own; other tabs get their usual size in a glass panel.
local LEGACY_W, LEGACY_H = 15.5, 7.1

local function get_formspec_lantern(self, tab)
	local C = lantern.colors
	local W = lantern.get_screen()

	local M = W >= 24 and 0.9 or 0.6
	local NW = W >= 24 and 5.0 or 4.4
	local x0 = M + NW + M
	-- Small windows: use more (smaller) units so that everything fits
	local H, px
	W, H, px = lantern.get_screen(x0 + LEGACY_W + M, 12.5)
	local CW = W - x0 - M

	self.lantern = { x = x0, y = M, w = CW, h = H - 2 * M, px = px,
		W = W, H = H, nav_x = M, nav_w = NW, nav_y_max = H - M - lantern.dp(48, px) }

	local content = tab.get_formspec(self, tab.name, tab.tabdata, tab.tabsize)

	local fs = {
		("formspec_version[6]size[%f,%f,false]padding[0,0]position[0.5,0.5]anchor[0.5,0.5]"):format(W, H),
		"bgcolor[;neither]",
		lantern.shade(),
	}

	local function dp(v) return lantern.dp(v, px) end

	-- Sidebar backdrop
	local SW = M + NW + M * 0.5
	fs[#fs + 1] = ("box[0,0;%f,%f;#080B118C]box[%f,0;%f,%f;#FFFFFF0F]"):format(
			SW, H, SW, dp(1), H)

	-- Brand: logo, wordmark and edition
	local logo_s = dp(38)
	local by = M + 0.1
	fs[#fs + 1] = ("image[%f,%f;%f,%f;%s]"):format(M, by, logo_s, logo_s,
			core.formspec_escape(defaulttexturedir .. "logo.png"))
	local tx = M + logo_s + dp(12)
	fs[#fs + 1] = ("style_type[label;font=bold;font_size=*1.45;textcolor=%s]label[%f,%f;%s]"):format(
			C.text, tx, by + logo_s * 0.3, "M I N E T E S T")
	fs[#fs + 1] = ("style_type[label;font=bold;font_size=*0.7;textcolor=%s]label[%f,%f;%s]"):format(
			C.amber, tx + dp(1), by + logo_s * 0.82, "R E M A S T E R E D")
	fs[#fs + 1] = "style_type[label;font=;font_size=;textcolor=]"

	-- Navigation
	local item_h = dp(40)
	local y = by + logo_s + dp(44)
	local icon_s = dp(18)
	local function nav_item(name, caption, icon, selected, badge)
		fs[#fs + 1] = lantern.button_style(name, selected and "nav_selected" or "nav")
		fs[#fs + 1] = ("button[%f,%f;%f,%f;%s;]"):format(M, y, NW, item_h, name)
		fs[#fs + 1] = ("style_type[label;textcolor=%s%s]label[%f,%f;%s]style_type[label;textcolor=;font=]"):format(
				selected and C.amber_light or C.nav_text, selected and ";font=bold" or "",
				M + dp(14 + 18 + 14), y + item_h / 2, caption)
		fs[#fs + 1] = ("image[%f,%f;%f,%f;%s]"):format(M + dp(14), y + (item_h - icon_s) / 2,
				icon_s, icon_s, lantern.tex(icon))
		if badge then
			fs[#fs + 1] = ("style_type[label;font_size=*0.8;textcolor=%s]label[%f,%f;%s]"):format(
					C.dim, M + NW - dp(14) - lantern.text_width(badge, px, 0.8), y + item_h / 2, badge)
			fs[#fs + 1] = "style_type[label;font_size=;textcolor=]"
		end
		y = y + item_h + dp(4)
	end

	local icons = {
		["local"] = "lantern_icon_play.png",
		online = "lantern_icon_globe.png",
		content = "lantern_icon_layers.png",
		about = "lantern_icon_info.png",
	}
	local nav_captions = {
		["local"] = fgettext("Singleplayer"),
		online = fgettext("Multiplayer"),
	}
	local function tab_item(i)
		local t = self.tablist[i]
		local caption = t.caption
		if type(caption) == "function" then
			caption = caption(self)
		end
		-- "Content [3]" -> "Content" with a "3 updates" badge
		local badge
		local base, count = caption:match("^(.-)%s*\\?%[(%d+)\\?%]$")
		if base then
			caption = base
			badge = fgettext("$1 updates", count)
		end
		nav_item("lantern_nav_" .. i, nav_captions[t.name] or caption,
				icons[t.name] or "lantern_icon_play.png", i == self.last_tab_index, badge)
	end
	local about_index
	for i = 1, #self.tablist do
		if self.tablist[i].name == "about" then
			about_index = i
		else
			tab_item(i)
		end
	end
	if self.end_button then
		nav_item(self.end_button.name, self.end_button.label, "lantern_icon_gear.png", false)
	end
	if about_index then
		tab_item(about_index)
	end

	-- Version, bottom of the sidebar
	local version = core.get_version()
	fs[#fs + 1] = ("style_type[label;font_size=*0.8;textcolor=%s]label[%f,%f;%s]label[%f,%f;%s]"):format(
			C.dim, M, H - M - dp(26), core.formspec_escape(version.display_name or version.project),
			M, H - M - dp(8), core.formspec_escape(version.hash or version.string))
	fs[#fs + 1] = "style_type[label;font_size=;textcolor=]"
	self.lantern.nav_bottom = y

	-- Content
	if tab.lantern_layout then
		fs[#fs + 1] = content
	else
		local caption = tab.caption
		if type(caption) == "function" then
			caption = caption(self)
		end
		fs[#fs + 1] = lantern.heading(x0, M + 0.35, caption)
		local cy = M + 1.3
		fs[#fs + 1] = lantern.panel(x0 - 0.15, cy - 0.15, LEGACY_W + 0.3, LEGACY_H + 0.3)
		fs[#fs + 1] = ("container[%f,%f]"):format(x0, cy)
		fs[#fs + 1] = content
		fs[#fs + 1] = "container_end[]"
	end

	return table.concat(fs)
end

--------------------------------------------------------------------------------
local function get_formspec(self)
	if self.hidden or (self.parent ~= nil and self.parent.hidden) then
		return ""
	end
	local tab = self.tablist[self.last_tab_index]

	if self.parent == nil and self.use_lantern and self.use_lantern() then
		return get_formspec_lantern(self, tab)
	end
	self.lantern = nil

	local content, prepend = tab.get_formspec(self, tab.name, tab.tabdata, tab.tabsize)

	local TOUCH_GUI = core.settings:get_bool("touch_gui")

	local orig_tsize = tab.tabsize or { width = self.width, height = self.height }
	local tsize = { width = orig_tsize.width, height = orig_tsize.height }
	tsize.height = tsize.height
		+ TABHEADER_H -- tabheader included in formspec size
		+ (TOUCH_GUI and GAMEBAR_OFFSET_TOUCH or GAMEBAR_OFFSET_DESKTOP)
		+ GAMEBAR_H -- gamebar included in formspec size

	if self.parent == nil and not prepend then
		prepend = string.format("size[%f,%f,%s]", tsize.width, tsize.height,
				dump(self.fixed_size))

		local anchor_pos = TABHEADER_H + orig_tsize.height / 2
		prepend = prepend .. ("anchor[0.5,%f]"):format(anchor_pos / tsize.height)

		if tab.formspec_version then
			prepend = ("formspec_version[%d]"):format(tab.formspec_version) .. prepend
		end
	end

	local end_button_size = 0.75

	local tab_header_size = { width = tsize.width, height = TABHEADER_H }
	if self.end_button then
		tab_header_size.width = tab_header_size.width - end_button_size - 0.1
	end

	local formspec = (prepend or "")
	formspec = formspec .. ("bgcolor[;neither]container[0,%f]box[0,0;%f,%f;#0000008C]"):format(
			TABHEADER_H, orig_tsize.width, orig_tsize.height)
	formspec = formspec .. self:tab_header(tab_header_size) .. content

	if self.end_button then
		formspec = formspec ..
				("style[%s;noclip=true;border=false]"):format(self.end_button.name) ..
				("tooltip[%s;%s]"):format(self.end_button.name, self.end_button.label) ..
				("image_button[%f,%f;%f,%f;%s;%s;]"):format(
						self.width - end_button_size,
						(-tab_header_size.height - end_button_size) / 2,
						end_button_size,
						end_button_size,
						core.formspec_escape(self.end_button.icon),
						self.end_button.name)
	end

	formspec = formspec .. "container_end[]"

	return formspec
end

--------------------------------------------------------------------------------
local function handle_buttons(self,fields)

	if self.hidden then
		return false
	end

	if self:handle_tab_buttons(fields) then
		return true
	end

	if self.end_button and fields[self.end_button.name] then
		return self.end_button.on_click(self)
	end

	if self.glb_btn_handler ~= nil and
		self.glb_btn_handler(self, fields) then
		return true
	end

	local tab = self.tablist[self.last_tab_index]
	if tab.button_handler ~= nil then
		return tab.button_handler(self, fields, tab.name, tab.tabdata)
	end

	return false
end

--------------------------------------------------------------------------------
local function handle_events(self,event)

	if self.hidden then
		return false
	end

	if self.glb_evt_handler ~= nil and
		self.glb_evt_handler(self,event) then
		return true
	end

	local tab = self.tablist[self.last_tab_index]
	if tab.evt_handler ~= nil then
		return tab.evt_handler(self, event, tab.name, tab.tabdata)
	end

	return false
end


--------------------------------------------------------------------------------
local function tab_header(self, size)
	local toadd = ""

	for i = 1, #self.tablist do
		if toadd ~= "" then
			toadd = toadd .. ","
		end

		local caption = self.tablist[i].caption
		if type(caption) == "function" then
			caption = caption(self)
		end

		toadd = toadd .. caption
	end
	return string.format("tabheader[%f,%f;%f,%f;%s;%s;%i;true;false]",
			self.header_x, self.header_y, size.width, size.height, self.name, toadd, self.last_tab_index)
end

--------------------------------------------------------------------------------
local function switch_to_tab(self, index)
	--first call on_change for tab to leave
	if self.tablist[self.last_tab_index].on_change ~= nil then
		self.tablist[self.last_tab_index].on_change("LEAVE",
				self.current_tab, self.tablist[index].name)
	end

	--update tabview data
	self.last_tab_index = index
	local old_tab = self.current_tab
	self.current_tab = self.tablist[index].name

	if (self.autosave_tab) then
		core.settings:set(self.name .. "_LAST",self.current_tab)
	end

	-- call for tab to enter
	if self.tablist[index].on_change ~= nil then
		self.tablist[index].on_change("ENTER",
				old_tab,self.current_tab)
	end
end

--------------------------------------------------------------------------------
local function handle_tab_buttons(self,fields)
	--save tab selection to config file
	if fields[self.name] then
		local index = tonumber(fields[self.name])
		switch_to_tab(self, index)
		return true
	end

	for i = 1, #self.tablist do
		if fields["lantern_nav_" .. i] then
			if i ~= self.last_tab_index then
				switch_to_tab(self, i)
			end
			return true
		end
	end

	return false
end

--------------------------------------------------------------------------------
local function set_tab_by_name(self, name)
	for i=1,#self.tablist,1 do
		if self.tablist[i].name == name then
			switch_to_tab(self, i)
			return true
		end
	end

	return false
end

--------------------------------------------------------------------------------
local function hide_tabview(self)
	self.hidden=true

	--call on_change as we're not gonna show self tab any longer
	if self.tablist[self.last_tab_index].on_change ~= nil then
		self.tablist[self.last_tab_index].on_change("LEAVE",
				self.current_tab, nil)
	end
end

--------------------------------------------------------------------------------
local function show_tabview(self)
	self.hidden=false

	-- call for tab to enter
	if self.tablist[self.last_tab_index].on_change ~= nil then
		self.tablist[self.last_tab_index].on_change("ENTER",
				nil,self.current_tab)
	end
end

local tabview_metatable = {
	add                       = add_tab,
	handle_buttons            = handle_buttons,
	handle_events             = handle_events,
	get_formspec              = get_formspec,
	show                      = show_tabview,
	hide                      = hide_tabview,
	delete                    = function(self) ui.delete(self) end,
	set_parent                = function(self,parent) self.parent = parent end,
	set_autosave_tab          =
			function(self,value) self.autosave_tab = value end,
	set_tab                   = set_tab_by_name,
	set_global_button_handler =
			function(self,handler) self.glb_btn_handler = handler end,
	set_global_event_handler =
			function(self,handler) self.glb_evt_handler = handler end,
	set_fixed_size =
			function(self,state) self.fixed_size = state end,
	set_end_button =
			function(self, v) self.end_button = v end,
	-- `f` returns whether to use the full-window "lantern" layout
	set_lantern =
			function(self, f) self.use_lantern = f end,
	tab_header = tab_header,
	handle_tab_buttons = handle_tab_buttons
}

tabview_metatable.__index = tabview_metatable

--------------------------------------------------------------------------------
function tabview_create(name, size, tabheaderpos)
	local self = {}

	self.name     = name
	self.type     = "toplevel"
	self.width    = size.x
	self.height   = size.y
	self.header_x = tabheaderpos.x
	self.header_y = tabheaderpos.y

	setmetatable(self, tabview_metatable)

	self.fixed_size     = true
	self.hidden         = true
	self.current_tab    = nil
	self.last_tab_index = 1
	self.tablist        = {}

	self.autosave_tab   = false

	ui.add(self)
	return self
end
