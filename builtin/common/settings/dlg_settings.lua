-- Luanti
-- Copyright (C) 2022 rubenwardy
-- SPDX-License-Identifier: LGPL-2.1-or-later


local path = core.get_builtin_path() .. "common" .. DIR_DELIM .. "settings" .. DIR_DELIM

local component_funcs =  dofile(path .. "components.lua")
local shadows_component =  dofile(path .. "shadows_component.lua")

local loaded = false
local info_icon_path = core.formspec_escape(defaulttexturedir .. "settings_info.png")
local reset_icon_path = core.formspec_escape(defaulttexturedir .. "settings_reset.png")
local all_pages = {}
local page_by_id = {}
local filtered_pages = all_pages
local filtered_page_by_id = page_by_id
-- Extra components that will automatically appear alongside a specific setting
-- [setting name] = { before = { <component>, ... }, after = { <component>, ... } }
local extra_components = {}


local function get_setting_info(name)
	for _, entry in ipairs(core.full_settingtypes) do
		if entry.type ~= "category" and entry.name == name then
			return entry
		end
	end

	return nil
end


local function add_page(page)
	assert(type(page.id) == "string")
	assert(type(page.title) == "string")
	assert(page.section == nil or type(page.section) == "string")
	assert(type(page.content) == "table")

	assert(not page_by_id[page.id], "Page " .. page.id .. " already registered")

	all_pages[#all_pages + 1] = page
	page_by_id[page.id] = page
	return page
end


local function load_settingtypes()
	local page = nil
	local section = nil
	local function ensure_page_started()
		if not page then
			page = add_page({
				id = (section or "general"):lower():gsub(" ", "_"),
				-- TRANSLATORS: Category for general settings
				title = section or fgettext_ne("General"),
				section = section,
				content = {},
			})
		end
	end

	for _, entry in ipairs(core.full_settingtypes) do
		if entry.type == "category" then
			if entry.level == 0 then
				section = entry.name
				page = nil
			elseif entry.level == 1 then
				page = {
					id = ((section and section .. "_" or "") .. entry.name):lower():gsub(" ", "_"),
					title = entry.readable_name or entry.name,
					section = section,
					content = {},
				}

				page = add_page(page)
			elseif entry.level == 2 then
				ensure_page_started()
				page.content[#page.content + 1] = {
					heading = fgettext_ne(entry.readable_name or entry.name),
				}
			end
		else
			ensure_page_started()
			page.content[#page.content + 1] = entry.name
		end
	end
end


local function load()
	if loaded then
		return
	end
	loaded = true

	core.full_settingtypes = settingtypes.parse_config_file(false, true)

	local touchscreen_layout = {
		query_text = fgettext_ne("Touchscreen layout"),
		requires = {
			touchscreen = true,
		},
		context = "client",
		get_formspec = function(self, avail_w)
			local btn_w = math.min(avail_w, 6)
			return ("button[0,0;%f,0.8;btn_touch_layout;%s]"):format(btn_w, fgettext("Touchscreen layout")), 0.8
		end,
		on_submit = function(self, fields)
			if fields.btn_touch_layout then
				core.show_touchscreen_layout()
			end
		end,
	}

	add_page({
		id = "accessibility",
		title = fgettext_ne("Accessibility"),
		content = {
			"language",
			{ heading = fgettext_ne("General") },
			"font_size",
			"chat_font_size",
			"gui_scaling",
			"hud_scaling",
			"show_nametag_backgrounds",
			{ heading = fgettext_ne("Chat") },
			"console_height",
			"console_alpha",
			"console_color",
			{ heading = fgettext_ne("Controls") },
			"autojump",
			"safe_dig_and_place",
			{ heading = fgettext_ne("Movement") },
			"arm_inertia",
			"view_bobbing_amount",
			{ heading = fgettext_ne("Damage") },
			"hurt_flash_enabled"
		},
	})

	load_settingtypes()

	-- insert after "touch_controls"
	table.insert(page_by_id.controls_touchscreen.content, 2, touchscreen_layout)

	extra_components["secure.trusted_mods"] = {
		before = {
			component_funcs.note(fgettext_ne(
				"Any mods listed in \"Trusted Mods\" will have unrestricted access to "..
				"user data and programs on your device. This is not normally needed. "..
				"Make sure you can trust the mod's code and its author beforehand!"
			), "#e42", 3)
		}
	}

	extra_components["enable_dynamic_shadows"] = {
		after = { shadows_component }
	}

	extra_components["enable_auto_exposure"] = {
		after = {
			--[[ TRANSLATORS: "automatic exposure" refers to light. This note
			will be displayed for the graphics setting 'enable_auto_exposure' ]]
			component_funcs.note(fgettext_ne("(The game will need to enable automatic exposure as well)"))
		}
	}
	extra_components["enable_bloom"] = {
		after = {
			component_funcs.note(fgettext_ne("(The game will need to enable bloom as well)"))
		}
	}
	extra_components["enable_volumetric_lighting"] = {
		after = {
			component_funcs.note(fgettext_ne("(The game will need to enable volumetric lighting as well)"))
		}
	}

	-- These must not be translated, as they need to show in the local
	-- language no matter the user's current language.
	-- This list must be kept in sync with src/unsupported_language_list.txt.
	get_setting_info("language").option_labels = {
		[""] = fgettext_ne("(Use system language)"),
		--ar = " [ar]", blacklisted
		be = "Беларуская [be]",
		bg = "Български [bg]",
		ca = "Català [ca]",
		cs = "Česky [cs]",
		cy = "Cymraeg [cy]",
		da = "Dansk [da]",
		de = "Deutsch [de]",
		--dv = " [dv]", blacklisted
		el = "Ελληνικά [el]",
		en = "English [en]",
		eo = "Esperanto [eo]",
		es = "Español [es]",
		et = "Eesti [et]",
		eu = "Euskara [eu]",
		fi = "Suomi [fi]",
		fil = "Wikang Filipino [fil]",
		fr = "Français [fr]",
		gd = "Gàidhlig [gd]",
		gl = "Galego [gl]",
		--he = " [he]", blacklisted
		--hi = " [hi]", blacklisted
		hu = "Magyar [hu]",
		id = "Bahasa Indonesia [id]",
		it = "Italiano [it]",
		ja = "日本語 [ja]",
		jbo = "Lojban [jbo]",
		kk = "Қазақша [kk]",
		--kn = " [kn]", blacklisted
		ko = "한국어 [ko]",
		ky = "Kırgızca / Кыргызча [ky]",
		lt = "Lietuvių [lt]",
		lv = "Latviešu [lv]",
		mn = "Монгол [mn]",
		mr = "मराठी [mr]",
		ms = "Bahasa Melayu [ms]",
		--ms_Arab = " [ms_Arab]", blacklisted
		nb = "Norsk Bokmål [nb]",
		nl = "Nederlands [nl]",
		nn = "Norsk Nynorsk [nn]",
		oc = "Occitan [oc]",
		pl = "Polski [pl]",
		pt = "Português [pt]",
		pt_BR = "Português do Brasil [pt_BR]",
		ro = "Română [ro]",
		ru = "Русский [ru]",
		sk = "Slovenčina [sk]",
		sl = "Slovenščina [sl]",
		sr_Cyrl = "Српски [sr_Cyrl]",
		sr_Latn = "Srpski (Latinica) [sr_Latn]",
		sv = "Svenska [sv]",
		sw = "Kiswahili [sw]",
		--th = " [th]", blacklisted
		tr = "Türkçe [tr]",
		tt = "Tatarça [tt]",
		uk = "Українська [uk]",
		vi = "Tiếng Việt [vi]",
		zh_CN = "中文 (简体) [zh_CN]",
		zh_TW = "正體中文 (繁體) [zh_TW]",
	}

	get_setting_info("touch_controls").option_labels = {
		-- TRANSLATORS: Automatic
		["auto"] = fgettext_ne("Auto"),
		["true"] = fgettext_ne("Enabled"),
		["false"] = fgettext_ne("Disabled"),
	}

	get_setting_info("touch_interaction_style").option_labels = {
		-- TRANSLATORS: Touchscreen interaction style
		["tap"] = fgettext_ne("Tap"),
		-- TRANSLATORS: Touchscreen interaction style
		["tap_crosshair"] = fgettext_ne("Tap with crosshair"),
		-- TRANSLATORS: Touchscreen interaction style
		["buttons_crosshair"] = fgettext("Buttons with crosshair"),
	}

	get_setting_info("touch_punch_gesture").option_labels = {
		-- TRANSLATORS: Touchscreen gesture
		["short_tap"] = fgettext_ne("Short tap"),
		-- TRANSLATORS: Touchscreen gesture
		["long_tap"] = fgettext_ne("Long tap"),
	}
end


-- See if setting matches keywords
local function get_setting_match_weight(entry, query_keywords)
	local setting_score = 0
	for _, keyword in ipairs(query_keywords) do
		if string.find(entry.name:lower(), keyword, 1, true) then
			setting_score = setting_score + 1
		end

		if entry.readable_name and
				string.find(fgettext(entry.readable_name):lower(), keyword, 1, true) then
			setting_score = setting_score + 1
		end

		if entry.comment and
				string.find(fgettext_ne(entry.comment):lower(), keyword, 1, true) then
			setting_score = setting_score + 1
		end
	end

	return setting_score
end


local function filter_page_content(page, query_keywords)
	if #query_keywords == 0 then
		return page.content, 0
	end

	local retval = {}
	local i = 1
	local max_weight = 0
	for _, content in ipairs(page.content) do
		if type(content) == "string" then
			local setting = get_setting_info(content)
			assert(setting, "Unknown setting: " .. content)

			local weight = get_setting_match_weight(setting, query_keywords)
			if weight > 0 then
				max_weight = math.max(max_weight, weight)
				retval[i] = content
				i = i + 1
			end
		elseif type(content) == "table" and content.query_text then
			for _, keyword in ipairs(query_keywords) do
				local text = content.query_text:lower()
				if string.find(text, keyword, 1, true) then
					max_weight = math.max(max_weight, 1)
					retval[i] = content
					i = i + 1
					break
				end
			end
		end
	end
	return retval, max_weight
end


local function update_filtered_pages(query)
	filtered_pages = {}
	filtered_page_by_id = {}

	local query_keywords = {}
	for word in query:lower():gmatch("%S+") do
		table.insert(query_keywords, word)
	end

	local best_page = nil
	local best_page_weight = -1

	for _, page in ipairs(all_pages) do
		local content, page_weight = filter_page_content(page, query_keywords)
		if page_has_contents(page, content) then
			local new_page = table.copy(page)
			new_page.content = content

			filtered_pages[#filtered_pages + 1] = new_page
			filtered_page_by_id[new_page.id] = new_page

			if page_weight > best_page_weight then
				best_page = new_page
				best_page_weight = page_weight
			end
		end
	end

	return best_page and best_page.id or nil
end


local shown_contexts = {
	common = true,
	client = true,
	server = INIT ~= "pause_menu" or core.is_internal_server(),
	world_creation = INIT ~= "pause_menu",
}

local function check_requirements(name, requires, context)
	if context and not shown_contexts[context] then
		return false
	end

	if requires == nil then
		return true
	end

	local touch_support = core.irrlicht_device_supports_touch()
	local touch_controls = core.settings:get("touch_controls")
	local touch_interaction_style = core.settings:get("touch_interaction_style")
	local shadows_support = core.driver_supports_shadows()
	local special = {
		android = PLATFORM == "Android",
		desktop = PLATFORM ~= "Android",
		touch_support = touch_support,
		-- When touch_controls is "auto", we don't know which input method will
		-- be used, so we show settings for both.
		touchscreen = touch_support and (touch_controls == "auto" or core.is_yes(touch_controls)),
		keyboard_mouse = not touch_support or (touch_controls == "auto" or not core.is_yes(touch_controls)),
		touch_interaction_style_tap = touch_interaction_style ~= "buttons_crosshair",
		shadows_support = shadows_support,
	}

	for req_key, req_value in pairs(requires) do
		if special[req_key] == nil then
			local required_setting = get_setting_info(req_key)
			if required_setting == nil then
				core.log("warning", "Unknown setting " .. req_key .. " required by " .. (name or "???"))
			elseif required_setting.type ~= "bool" then
				core.log("warning", "Setting " .. req_key .. " of type " .. required_setting.type ..
					" used as requirement by " .. (name or "???") .. ", only bool is allowed")
			end
			local actual_value = core.settings:get_bool(req_key,
				required_setting and core.is_yes(required_setting.default))
			if actual_value ~= req_value  then
				return false
			end
		elseif special[req_key] ~= req_value then
			return false
		end
	end

	return true
end


function page_has_contents(page, actual_content)
	local is_advanced =
			page.id:sub(1, #"client_and_server") == "client_and_server" or
			page.id:sub(1, #"mapgen") == "mapgen" or
			page.id:sub(1, #"advanced") == "advanced"
	local show_advanced = core.settings:get_bool("show_advanced")
	if is_advanced and not show_advanced then
		return false
	end

	for _, item in ipairs(actual_content) do
		if item == false or item.heading then --luacheck: ignore
			-- skip
		else
			return true
		end
	end

	return false
end


local function build_page_components(page)
	-- Filter settings based on requirements
	local content = {}
	local settings_off = {}
	local last_heading
	for _, item in ipairs(page.content) do
		if item == false then --luacheck: ignore
			-- skip
		elseif item.heading then
			last_heading = item
		else
			local name, requires, context
			local setting
			if type(item) == "string" then
				setting = get_setting_info(item)
				assert(setting, "Unknown setting: " .. item)
				name = setting.name
				requires = setting.requires
				context = setting.context
			elseif item.get_formspec then
				name = item.id
				requires = item.requires
				context = item.context
			else
				error("Unknown content in page: " .. dump(item))
			end

			if check_requirements(name, requires, context) then
				if last_heading then
					content[#content + 1] = last_heading
					last_heading = nil
				end
				local ex = extra_components[name]
				if ex and ex.before then
					table.insert_all(content, ex.before)
				end
				content[#content + 1] = item
				if ex and ex.after then
					table.insert_all(content, ex.after)
				end
			elseif setting then
				settings_off[#settings_off + 1] = setting
			end
		end
	end

	-- Create components
	local retval = {}
	for i, item in ipairs(content) do
		if type(item) == "string" then
			local setting = get_setting_info(item)
			local component_func = component_funcs[setting.type]
			assert(component_func, "Unknown setting type: " .. setting.type)
			retval[i] = component_func(setting)
		elseif item.get_formspec then
			retval[i] = item
		elseif item.heading then
			retval[i] = component_funcs.heading(item.heading)
		end
	end

	if #settings_off > 0 then
		retval[#retval + 1] = component_funcs.heading(fgettext_ne("Unavailable"),
			-- luacheck: ignore
			fgettext_ne("These settings are unavailable due to your platform, hardware or in combination with the current settings.")
		)
		retval[#retval + 1] = component_funcs.unavail_list(settings_off)
	end
	return retval
end


-- Renders the components of the current page into a scroll container
-- at x, y with the given width and height (scrollbar to the right of it).
local function add_page_components(fs, dialogdata, page, x, y0, right_pane_width, height, scrollbar_w, ctx)
	if not dialogdata.components then
		dialogdata.components = page and build_page_components(page) or {}
	end

	fs[#fs + 1] = ("scroll_container[%f,%f;%f,%f;rightscroll;vertical;0.1;0.25]"):format(
			x, y0, right_pane_width, height)

	local y = 0.25
	for i, comp in ipairs(dialogdata.components) do
		fs[#fs + 1] = ("container[0,%f]"):format(y)

		local avail_w = right_pane_width - 0.25
		if not comp.full_width then
			avail_w = avail_w - 1.4
		end
		if comp.max_w then
			avail_w = math.min(avail_w, comp.max_w)
		end

		if ctx then
			ctx.full_w = right_pane_width - 0.25 - (comp.full_width and 0 or 1.4)
		end
		local comp_fs, used_h = comp:get_formspec(avail_w, ctx)
		fs[#fs + 1] = comp_fs

		fs[#fs + 1] = "style_type[image_button;border=false;padding=]"

		local show_reset = comp.resettable and comp.setting
		local show_info = comp.info_text and comp.info_text ~= ""
		if show_reset or show_info then
			-- ensure there's enough space for reset/info
			used_h = math.max(used_h, 0.5)
		end
		local info_reset_y = used_h / 2 - 0.25

		if show_reset then
			local default = comp.setting.default

			if comp.setting.type == "bool" then
				if default == "true" then
					default = fgettext_ne("Enabled")
				elseif default == "false" then
					default = fgettext_ne("Disabled")
				end
			elseif comp.setting.type == "key" then
				local keys = default:split("|")
				for k, v in pairs(keys) do
					keys[k] = core.get_key_description(v)
				end
				if #keys > 0 then
					default = table.concat(keys, " | ")
				else
					-- TRANSLATORS: Indicates that the action does not have a corresponding keybinding.
					default = fgettext_ne("Not bound")
				end
			else
				local sinfo = get_setting_info(comp.setting.name)
				if sinfo and sinfo.option_labels and sinfo.option_labels[default] then
					default = sinfo.option_labels[default]
				elseif default == "" then
					-- TRANSLATORS: Shown when a default setting is the empty string
					default = fgettext_ne("<empty>")
				end
			end

			local reset_tooltip = default and
					-- TRANSLATORS: $1 will be replaced with a default setting value
					fgettext("Reset setting to default: $1", tostring(default)) or
					fgettext("Reset setting to default")
			fs[#fs + 1] = ("image_button[%f,%f;0.5,0.5;%s;%s;]"):format(
					right_pane_width - 1.4, info_reset_y, reset_icon_path, "reset_" .. i)
			fs[#fs + 1] = ("tooltip[%s;%s]"):format("reset_" .. i, reset_tooltip)
		end

		if show_info then
			local info_x = right_pane_width - 0.75
			fs[#fs + 1] = ("image[%f,%f;0.5,0.5;%s]"):format(info_x, info_reset_y, info_icon_path)
			fs[#fs + 1] = ("tooltip[%f,%f;0.5,0.5;%s]"):format(info_x, info_reset_y, fgettext(comp.info_text))
		end

		fs[#fs + 1] = "style_type[image_button;border=;padding=]"

		fs[#fs + 1] = "container_end[]"

		if used_h > 0 then
			local spacing = 0.25
			local next_comp = dialogdata.components[i + 1]
			if next_comp and next_comp.spacing then
				spacing = next_comp.spacing
			end

			y = y + used_h + spacing
		end
	end

	fs[#fs + 1] = "scroll_container_end[]"

	if y >= height then
		fs[#fs + 1] = ("scrollbar[%f,%f;%f,%f;vertical;rightscroll;%f]"):format(
				x + right_pane_width, y0, scrollbar_w, height, dialogdata.rightscroll or 0)
	end
end

local formspec_show_hack = false


--------------------------------------------------------------------------------
-- "lantern" UI theme (main menu and in-game): full-window layout with the page list
-- on the left and, on graphics pages, quality presets on the right.

local function use_lantern_layout()
	local lt = rawget(_G, "lantern")
	return (INIT == "mainmenu" or INIT == "pause_menu") and lt ~= nil and lt.enabled()
end

local B = function(v) return v and "true" or "false" end
local function preset(low, medium, high, ultra)
	return { low, medium, high, ultra }
end

-- Settings changed by the quality presets: { setting = { low, medium, high, ultra } }
local quality_settings = {
	viewing_range              = preset("100", "160", "200", "300"),
	leaves_style               = preset("simple", "fancy", "fancy", "fancy"),
	translucent_liquids        = preset(B(false), B(true), B(true), B(true)),
	enable_waving_leaves       = preset(B(false), B(true), B(true), B(true)),
	enable_waving_plants       = preset(B(false), B(true), B(true), B(true)),
	enable_waving_water        = preset(B(false), B(false), B(true), B(true)),
	enable_dynamic_shadows     = preset(B(false), B(false), B(true), B(true)),
	shadow_map_max_distance    = preset(nil, nil, "140", "210"),
	shadow_map_texture_size    = preset(nil, nil, "2048", "4096"),
	shadow_filters             = preset(nil, nil, "1", "2"),
	shadow_map_color           = preset(nil, nil, B(false), B(true)),
	cloud_style                = preset("blocky", "volumetric", "volumetric", "volumetric"),
	volumetric_clouds_quality  = preset(nil, "low", "medium", "high"),
	enable_natural_lighting    = preset(B(false), B(true), B(true), B(true)),
	enable_colored_lights      = preset(B(false), B(true), B(true), B(true)),
	enable_warm_lighting       = preset(B(false), B(true), B(true), B(true)),
	tone_mapping               = preset(B(false), B(true), B(true), B(true)),
	enable_translucent_foliage = preset(B(false), B(true), B(true), B(true)),
	enable_auto_materials      = preset(B(false), B(true), B(true), B(true)),
	enable_night_sky           = preset(B(false), B(true), B(true), B(true)),
	enable_weather_surfaces    = preset(B(false), B(true), B(true), B(true)),
	enable_underwater_effects  = preset(B(false), B(true), B(true), B(true)),
	enable_water_caustics      = preset(B(false), B(true), B(true), B(true)),
	enable_water_reflections   = preset(B(false), B(false), B(true), B(true)),
	enable_ssr                 = preset(B(false), B(false), B(true), B(true)),
	enable_water_refraction    = preset(B(false), B(false), B(true), B(true)),
	enable_bloom               = preset(B(false), B(false), B(true), B(true)),
	enable_volumetric_lighting = preset(B(false), B(false), B(true), B(true)),
	enable_taa                 = preset(B(false), B(false), B(true), B(true)),
	enable_ssao                = preset(B(false), B(false), B(false), B(true)),
	enable_parallax            = preset(B(false), B(false), B(false), B(true)),
}

local quality_levels = {
	{ fgettext_ne("Low"), fgettext_ne("Fast. Plain lighting, blocky clouds.") },
	{ fgettext_ne("Medium"), fgettext_ne("Coloured light, soft clouds, night sky.") },
	{ fgettext_ne("High"), fgettext_ne("Shadows, reflections, light shafts.") },
	{ fgettext_ne("Ultra"), fgettext_ne("Everything, incl. ambient occlusion.") },
}

local function current_value(name)
	local info = get_setting_info(name)
	return core.settings:get(name) or (info and info.default)
end

local function same_value(a, b)
	if a == b then
		return true
	end
	local na, nb = tonumber(a), tonumber(b)
	return na ~= nil and na == nb
end

-- Returns the index of the active preset, or nil for a custom mix
local function detect_quality()
	for level = 1, #quality_levels do
		local match = true
		for name, values in pairs(quality_settings) do
			local want = values[level]
			if want ~= nil and get_setting_info(name) and
					not same_value(current_value(name), want) then
				match = false
				break
			end
		end
		if match then
			return level
		end
	end
	return nil
end

local function apply_quality(level)
	for name, values in pairs(quality_settings) do
		local want = values[level]
		if want ~= nil and get_setting_info(name) then
			core.settings:set(name, want)
		end
	end
end

-- 0..1, how heavy the enabled graphics settings are
local function current_cost()
	local sum, max = 0, 0
	for name, cost in pairs(component_funcs.setting_cost) do
		local info = get_setting_info(name)
		if info then
			max = max + cost
			local v = current_value(name)
			if info.type == "bool" then
				if core.is_yes(v) then
					sum = sum + cost
				end
			elseif info.type == "enum" then
				local idx = table.indexof(info.values, v)
				if idx > 1 then
					sum = sum + cost * (idx - 1) / (#info.values - 1)
				end
			end
		end
	end
	return max > 0 and sum / max or 0
end

local graphics_pages = {
	graphics_and_audio_graphics = true,
	graphics_and_audio_effects = true,
}

local function get_formspec_lantern(dialogdata)
	local C = lantern.colors
	local page_id = dialogdata.page_id or "accessibility"
	local page = filtered_page_by_id[page_id]
	local show_presets = graphics_pages[page_id] ~= nil

	local W, H, px = lantern.get_screen(25, 11.5)
	local scrollbar_w = core.settings:get_bool("touch_gui") and 0.6 or 0.4
	local M = 0.6
	local NW = 5.2
	local char_w = lantern.text_width("a", px)
	local function dp(v) return lantern.dp(v, px) end

	formspec_show_hack = not formspec_show_hack

	local fs = {
		("formspec_version[6]size[%f,%f,false]padding[0,0]position[0.5,0.5]anchor[0.5,0.5]"):format(W, H),
		-- in-game, the blurred world shows through (see g_menu_blur)
		INIT == "pause_menu" and "bgcolor[#0B0C1070;true]" or "bgcolor[#0B0C10E6;true]",
		formspec_show_hack and " " or "",
		("box[0,0;%f,%f;%s]box[%f,0;0.02,%f;#FFFFFF10]"):format(M + NW + M, H,
				INIT == "pause_menu" and "#0E1015C8" or "#0E1015F2", M + NW + M, H),
		-- Buttons without their own style (e.g. "Set") get the glass look
		("style_type[button;border=false;bgimg=%s;bgimg_middle=10;padding=-10;textcolor=%s]"):format(
				lantern.tex("lantern_button.png"), C.text),
		("style_type[button:hovered;bgimg=%s]"):format(lantern.tex("lantern_button_hovered.png")),
		("style_type[button:pressed;bgimg=%s]"):format(lantern.tex("lantern_button_pressed.png")),
	}
	local function add(...)
		for _, v in ipairs({...}) do
			fs[#fs + 1] = v
		end
	end

	-- Navigation: back, title, search
	local back_pad = math.floor(0.95 * px)
	add(("image[%f,%f;0.45,0.45;%s]"):format(M + 0.25, M + 0.15, lantern.tex("lantern_icon_back.png")),
		lantern.button_style("back", "nav", "halign=left;textcolor=" .. C.muted, back_pad),
		("button[%f,%f;%f,0.75;back;%s]"):format(M, M, NW, INIT == "pause_menu" and fgettext("Back") or fgettext("Back to menu")),
		lantern.heading(M + 0.1, M + 1.45, fgettext("Settings"), 1.8))

	local sy = M + 2.2
	local sh = dp(34)
	add(lantern.panel(M, sy, NW, sh, "lantern_glass.png"),
		("style[search_query;border=false;textcolor=%s]"):format(C.text),
		("field[%f,%f;%f,%f;search_query;;%s]"):format(M + 0.15, sy, NW - dp(80), sh,
				core.formspec_escape(dialogdata.query or "")),
		"field_enter_after_edit[search_query;true]",
		"field_close_on_enter[search_query;false]",
		"style[search,search_clear;border=false;bgimg=;padding=4]",
		("image_button[%f,%f;%f,%f;%s;search;]"):format(M + NW - dp(64), sy + dp(5), dp(24), dp(24),
				lantern.tex("search.png")),
		("image_button[%f,%f;%f,%f;%s;search_clear;]"):format(M + NW - dp(34), sy + dp(5), dp(24), dp(24),
				lantern.tex("clear.png")),
		"tooltip[search;", fgettext("Search"), "]",
		"tooltip[search_clear;", fgettext("Clear"), "]")

	-- Page list
	local ly = sy + sh + dp(16)
	local lh = H - ly - M - 1.2
	add(("scroll_container[%f,%f;%f,%f;leftscroll;vertical;0.1;0]"):format(M, ly, NW, lh))
	local y = 0
	local last_section = nil
	local item_h = dp(32)
	for _, other_page in ipairs(filtered_pages) do
		if other_page.section ~= last_section then
			if last_section ~= nil or y > 0 then
				y = y + 0.15
			end
			add(lantern.caption(0.15, y + 0.3, core.formspec_escape(fgettext_ne(other_page.section):upper())))
			last_section = other_page.section
			y = y + 0.6
		end
		-- ids can contain ':' (e.g. "Content: Games"), which style[] would read as a state
		local name = "page_" .. other_page.id:gsub("[^%w_]", "_")
		local selected = other_page.id == page_id
		add(lantern.button_style(name, selected and "nav_selected" or "nav",
				"halign=left" .. (selected and ";font=bold" or ""), math.floor(0.35 * px)),
			("button[0,%f;%f,%f;%s;%s]"):format(y, NW - 0.1, item_h, name, fgettext(other_page.title)))
		y = y + item_h + dp(2)
	end
	if #filtered_pages == 0 then
		add("label[0.15,0.35;", fgettext("No results"), "]")
	end
	add("scroll_container_end[]")
	if y >= lh then
		add(("scrollbar[%f,%f;%f,%f;vertical;leftscroll;%f]"):format(M + NW + 0.05, ly,
				scrollbar_w * 0.6, lh, dialogdata.leftscroll or 0))
	end

	-- Bottom of the navigation: display options
	local by = H - M - 0.95
	add(("box[%f,%f;%f,0.02;#FFFFFF14]"):format(M, by - 0.15, NW),
		("checkbox[%f,%f;show_technical_names;%s;%s]"):format(M + 0.1, by + 0.2,
				fgettext("Show technical names"), tostring(core.settings:get_bool("show_technical_names"))),
		("checkbox[%f,%f;show_advanced;%s;%s]"):format(M + 0.1, by + 0.7,
				fgettext("Show advanced settings"), tostring(core.settings:get_bool("show_advanced"))))

	-- Content
	local x0 = M + NW + M + 0.8
	local RW = show_presets and 6.2 or 0
	local cw = math.min(15, W - x0 - M - (show_presets and (RW + 0.7) or 0))
	local section = page and page.section
	if section then
		add(lantern.caption(x0, M + 0.25, core.formspec_escape(fgettext_ne(section):upper())))
	end
	add(lantern.heading(x0, M + 0.85, page and fgettext(page.title) or "", 2.0))

	local cy = M + 1.5
	add("scrollbaroptions[arrows=hide]")
	add_page_components(fs, dialogdata, page, x0 - 0.15, cy, cw - scrollbar_w, H - cy - 0.2,
			scrollbar_w, { lantern = true, px = px, char_w = char_w })
	-- the components set their own styles; restore the glass button style
	add(("style_type[button;bgimg=%s]"):format(lantern.tex("lantern_button.png")))

	-- Quality presets
	if show_presets then
		local rx = W - M - RW
		local ry = M + 1.5
		local quality = detect_quality()
		local rows_h = #quality_levels * 1.2
		local ph = 0.8 + rows_h + 0.3 + 2.0
		add(lantern.panel(rx, ry, RW, ph),
			lantern.caption(rx + 0.35, ry + 0.45, fgettext("QUALITY PRESET")))
		local qy = ry + 0.8
		for i, level in ipairs(quality_levels) do
			local name = "quality_" .. i
			local sel = quality == i
			add(lantern.button_style(name, sel and "primary" or "secondary",
					"halign=left" .. (sel and ";font=bold" or ""), math.floor(0.3 * px)),
				("button[%f,%f;%f,0.6;%s;%s]"):format(rx + 0.3, qy, 2.0, name, fgettext(level[1])),
				("style_type[label;font_size=*0.85;textcolor=%s]label[%f,%f;%s]style_type[label;font_size=;textcolor=]"):format(
						sel and C.amber_light or C.muted, rx + 0.3, qy + 0.85, fgettext(level[2])))
			qy = qy + 1.2
		end
		if not quality then
			add(("style_type[label;font_size=*0.85;textcolor=%s]label[%f,%f;%s]style_type[label;font_size=;textcolor=]"):format(
					C.amber_light, rx + 2.5, ry + 1.1, fgettext("Custom mix")))
		end

		-- Cost meter
		local my = qy + 0.2
		local cost = current_cost()
		add(("box[%f,%f;%f,0.02;#FFFFFF14]"):format(rx + 0.3, my - 0.15, RW - 0.6),
			lantern.caption(rx + 0.35, my + 0.25, fgettext("PERFORMANCE COST")))
		local segs = 10
		local filled = math.max(1, math.floor(cost * segs + 0.5))
		local sw = (RW - 0.6 - (segs - 1) * 0.06) / segs
		for i = 1, segs do
			local col = i > filled and "#FFFFFF1F" or (i <= 4 and C.cyan or (i <= 7 and C.amber_light or C.amber))
			add(("box[%f,%f;%f,0.16;%s]"):format(rx + 0.3 + (i - 1) * (sw + 0.06), my + 0.6, sw, col))
		end
		local words = cost < 0.25 and fgettext("Light") or cost < 0.5 and fgettext("Moderate") or
				cost < 0.75 and fgettext("Heavy") or fgettext("Very heavy")
		add(("label[%f,%f;%s]"):format(rx + 0.3, my + 1.1, words),
			("style_type[label;font_size=*0.85;textcolor=%s]label[%f,%f;%s]style_type[label;font_size=;textcolor=]"):format(
				C.dim, rx + 0.3, my + 1.55, fgettext("Each setting can still be changed on its own.")))
	end

	return table.concat(fs)
end


local function get_formspec(dialogdata)
	if use_lantern_layout() then
		return get_formspec_lantern(dialogdata)
	end

	local page_id = dialogdata.page_id or "accessibility"
	local page = filtered_page_by_id[page_id]

	local extra_h = 1 -- not included in tabsize.height
	local tabsize = {
		width = core.settings:get_bool("touch_gui") and 16.5 or 15.5,
		height = core.settings:get_bool("touch_gui") and (10 - extra_h) or 12,
	}

	local scrollbar_w = core.settings:get_bool("touch_gui") and 0.6 or 0.4

	local left_pane_width = core.settings:get_bool("touch_gui") and 4.5 or 4.25
	local left_pane_padding = 0.25
	local search_width = left_pane_width + scrollbar_w - (0.75 * 2)

	local back_w = 3
	local checkbox_w = (tabsize.width - back_w - 2*0.2) / 2
	local show_technical_names = core.settings:get_bool("show_technical_names")
	local show_advanced = core.settings:get_bool("show_advanced")

	formspec_show_hack = not formspec_show_hack

	-- "lantern" UI theme colors (see ui_theme setting)
	local lantern_ui = core.settings:get("ui_theme") ~= "classic"
	local col_bg = lantern_ui and "#0C0E12CC" or "#0000008C"
	local col_section = lantern_ui and "#F2A541" or "#ff0"
	local col_page = lantern_ui and "#FFFFFF0D" or "#3339"
	local col_page_selected = lantern_ui and "#F2A54140" or "#467832FF"

	local fs = {
		"formspec_version[6]",
		"size[", tostring(tabsize.width), ",", tostring(tabsize.height + extra_h), "]",
		core.settings:get_bool("touch_gui") and "padding[0.01,0.01]" or "",
		"bgcolor[#0000]",

		-- HACK: this is needed to allow resubmitting the same formspec
		formspec_show_hack and " " or "",

		"box[0,0;", tostring(tabsize.width), ",", tostring(tabsize.height), ";", col_bg, "]",

		("button[0,%f;%f,0.8;back;%s]"):format(
				tabsize.height + 0.2, back_w,
				-- TRANSLATORS: Button text to go back
				fgettext("Back")),

		("box[%f,%f;%f,0.8;" .. col_bg .. "]"):format(
			back_w + 0.2, tabsize.height + 0.2, checkbox_w),
		("checkbox[%f,%f;show_technical_names;%s;%s]"):format(
			back_w + 2*0.2, tabsize.height + 0.6,
			-- TRANSLATORS: Checkbox that toggles displaying the technical setting names
			fgettext("Show technical names"), tostring(show_technical_names)),

		("box[%f,%f;%f,0.8;" .. col_bg .. "]"):format(
			back_w + 2*0.2 + checkbox_w, tabsize.height + 0.2, checkbox_w),
		("checkbox[%f,%f;show_advanced;%s;%s]"):format(
			back_w + 3*0.2 + checkbox_w, tabsize.height + 0.6,
			fgettext("Show advanced settings"), tostring(show_advanced)),

		"field[0.25,0.25;", tostring(search_width), ",0.75;search_query;;",
			core.formspec_escape(dialogdata.query or ""), "]",
		"field_enter_after_edit[search_query;true]",
		"field_close_on_enter[search_query;false]", -- for pause menu env
		"container[", tostring(search_width + 0.25), ", 0.25]",
			"image_button[0,0;0.75,0.75;", core.formspec_escape(defaulttexturedir .. "search.png"), ";search;]",
			"image_button[0.75,0;0.75,0.75;", core.formspec_escape(defaulttexturedir .. "clear.png"), ";search_clear;]",
			"tooltip[search;", fgettext("Search"), "]",
			-- TRANSLATORS: Tooltip of a button that clears input
			"tooltip[search_clear;", fgettext("Clear"), "]",
		"container_end[]",
		("scroll_container[0.25,1.25;%f,%f;leftscroll;vertical;0.1;0]"):format(
			left_pane_width, tabsize.height - 1.5),
		lantern_ui and "style_type[button;border=false;bgcolor=#0000]" or
				"style_type[button;border=false;bgcolor=#3333]",
		lantern_ui and "style_type[button:hover;border=false;bgcolor=#FFF2]" or
				"style_type[button:hover;border=false;bgcolor=#6663]",
	}

	local y = 0
	local last_section = nil
	for _, other_page in ipairs(filtered_pages) do
		if other_page.section ~= last_section then
			fs[#fs + 1] = ("label[0.1,%f;%s]"):format(
				y + 0.41, core.colorize(col_section, fgettext(other_page.section)))
			last_section = other_page.section
			y = y + 0.82
		end
		fs[#fs + 1] = ("box[0,%f;%f,0.8;%s]"):format(
			y, left_pane_width-left_pane_padding, other_page.id == page_id and col_page_selected or col_page)
		fs[#fs + 1] = ("button[0,%f;%f,0.8;page_%s;%s]")
			:format(y, left_pane_width-left_pane_padding, other_page.id, fgettext(other_page.title))
		y = y + 0.82
	end

	if #filtered_pages == 0 then
		fs[#fs + 1] = "label[0.1,0.41;"
		-- TRANSLATORS: No search results
		fs[#fs + 1] = fgettext("No results")
		fs[#fs + 1] = "]"
	end

	fs[#fs + 1] = "scroll_container_end[]"

	if y >= tabsize.height - 1.25 then
		fs[#fs + 1] = ("scrollbar[%f,1.25;%f,%f;vertical;leftscroll;%f]"):format(
				left_pane_width + 0.25, scrollbar_w, tabsize.height - 1.5, dialogdata.leftscroll or 0)
	end

	fs[#fs + 1] = "style_type[button;border=;bgcolor=]"

	local right_pane_width = tabsize.width - left_pane_width - 0.375 - 2*scrollbar_w - 0.25
	add_page_components(fs, dialogdata, page, tabsize.width - right_pane_width - scrollbar_w, 0,
			right_pane_width, tabsize.height, scrollbar_w)

	return table.concat(fs, "")
end


-- On Android, closing the app via the "Recents screen" won't result in a clean
-- exit, discarding any setting changes made by the user.
-- To avoid that, we write the settings file in more cases on Android.
function write_settings_early()
	if PLATFORM == "Android" then
		core.settings:write()
	end
end

local function regenerate_page_list(dialogdata)
	local suggested_page_id = update_filtered_pages(dialogdata.query)

	dialogdata.components = nil

	if not filtered_page_by_id[dialogdata.page_id] then
		dialogdata.leftscroll = 0
		dialogdata.rightscroll = 0

		dialogdata.page_id = suggested_page_id
	end
end

local function buttonhandler(this, fields)
	local dialogdata = this.data
	dialogdata.leftscroll = core.explode_scrollbar_event(fields.leftscroll).value or dialogdata.leftscroll
	dialogdata.rightscroll = core.explode_scrollbar_event(fields.rightscroll).value or dialogdata.rightscroll
	dialogdata.query = fields.search_query

	-- "fields.quit" is for the pause menu env
	if fields.back or fields.quit then
		this:delete()
		return true
	end

	if fields.show_technical_names ~= nil then
		local value = core.is_yes(fields.show_technical_names)
		core.settings:set_bool("show_technical_names", value)
		write_settings_early()

		return true
	end

	if fields.show_advanced ~= nil then
		local value = core.is_yes(fields.show_advanced)
		core.settings:set_bool("show_advanced", value)
		write_settings_early()
		regenerate_page_list(dialogdata)

		return true
	end

	if fields.search or fields.key_enter_field == "search_query" then
		dialogdata.components = nil
		dialogdata.leftscroll = 0
		dialogdata.rightscroll = 0

		dialogdata.page_id = update_filtered_pages(dialogdata.query)

		return true
	end
	if fields.search_clear then
		dialogdata.query = ""
		dialogdata.components = nil
		dialogdata.leftscroll = 0
		dialogdata.rightscroll = 0

		dialogdata.page_id = update_filtered_pages("")
		return true
	end

	for i = 1, 4 do
		if fields["quality_" .. i] then
			apply_quality(i)
			write_settings_early()
			dialogdata.components = nil
			return true
		end
	end

	for _, page in ipairs(all_pages) do
		if fields["page_" .. page.id] or fields["page_" .. page.id:gsub("[^%w_]", "_")] then
			dialogdata.page_id = page.id
			dialogdata.components = nil
			dialogdata.rightscroll = 0
			return true
		end
	end

	local function after_setting_change(comp)
		write_settings_early()
		if comp.setting and comp.setting.name == "touch_controls" then
			-- Changing the "touch_controls" setting may result in a different
			-- page list.
			regenerate_page_list(dialogdata)
		else
			-- Clear components so they regenerate
			dialogdata.components = nil
		end
	end

	for i, comp in ipairs(dialogdata.components) do
		if comp.on_submit and comp:on_submit(fields, this) then
			after_setting_change(comp)
			return true
		end
		if comp.setting and fields["reset_" .. i] then
			core.settings:remove(comp.setting.name)
			after_setting_change(comp)
			return true
		end
	end

	return false
end


local function eventhandler(event)
	if event == "DialogShow" then
		-- Don't show the header image behind the dialog.
		mm_game_theme.set_engine(true)
		return true
	end
	if event == "FullscreenChange" then
		-- Refresh the formspec to keep the fullscreen checkbox up to date.
		ui.update()
		return true
	end

	return false
end


if INIT == "mainmenu" then
	function create_settings_dlg(page_id)
		load()
		local dlg = dialog_create("dlg_settings", get_formspec, buttonhandler, eventhandler)

		dlg.data.page_id = page_id or update_filtered_pages("")

		return dlg
	end

else
	assert(INIT == "pause_menu")

	local dialog

	core.register_on_formspec_input(function(formname, fields)
		if dialog and formname == "__builtin:settings" then
			-- buttonhandler returning true means we should update the formspec.
			-- dialog is re-checked since the buttonhandler may have closed it.
			if buttonhandler(dialog, fields) and dialog then
				core.show_formspec("__builtin:settings", get_formspec(dialog.data))
			end
			return true
		end
	end)

	core.open_settings = function()
		load()
		dialog = {}
		dialog.data = {}
		dialog.data.page_id = update_filtered_pages("")
		dialog.delete = function()
			dialog = nil
			-- only needed for the "fields.back" case, in the "fields.quit"
			-- case it's a no-op
			core.show_formspec("__builtin:settings", "")
		end

		core.show_formspec("__builtin:settings", get_formspec(dialog.data))
	end
end
