// Luanti
// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2010-2013 celeron55, Perttu Ahola <celeron55@gmail.com>

#include "game_formspec.h"

#include "gettext.h"
#include "nodemetadata.h"
#include "renderingengine.h"
#include "client.h"
#include "scripting_client.h"
#include "cpp_api/s_client_common.h"
#include "clientmap.h"
#include "gui/guiFormSpecMenu.h"
#include "gui/mainmenumanager.h"
#include "gui/touchcontrols.h"
#include "gui/touchscreeneditor.h"
#include "gui/guiPasswordChange.h"
#include "gui/guiPasswordChange.h"
#include "gui/guiOpenURL.h"
#include "gui/guiVolumeChange.h"
#include "localplayer.h"

/*
	Text input system
*/

struct TextDestNodeMetadata : public TextDest
{
	TextDestNodeMetadata(v3s16 p, Client *client)
	{
		m_p = p;
		m_client = client;
	}
	void gotText(const StringMap &fields)
	{
		m_client->sendNodemetaFields(m_p, "", fields);
	}

	v3s16 m_p;
	Client *m_client;
};

struct TextDestPlayerInventory : public TextDest
{
	TextDestPlayerInventory(Client *client)
	{
		m_client = client;
		m_formname.clear();
	}
	TextDestPlayerInventory(Client *client, const std::string &formname)
	{
		m_client = client;
		m_formname = formname;
	}
	void gotText(const StringMap &fields)
	{
		m_client->sendInventoryFields(m_formname, fields);
	}

	Client *m_client;
};

struct LocalScriptingFormspecHandler : public TextDest
{
	LocalScriptingFormspecHandler(const std::string &formname, ScriptApiClientCommon *script)
	{
		m_formname = formname;
		m_script = script;
	}

	void gotText(const StringMap &fields)
	{
		m_script->on_formspec_input(m_formname, fields);
	}

	ScriptApiClientCommon *m_script = nullptr;
};

struct HardcodedPauseFormspecHandler : public TextDest
{
	HardcodedPauseFormspecHandler()
	{
		m_formname = "MT_PAUSE_MENU";
	}

	void gotText(const StringMap &fields)
	{
		if (fields.find("btn_settings") != fields.end()) {
			g_gamecallback->openSettings();
			return;
		}

		if (fields.find("btn_sound") != fields.end()) {
			g_gamecallback->changeVolume();
			return;
		}

		if (fields.find("btn_exit_menu") != fields.end()) {
			g_gamecallback->disconnect();
			return;
		}

		if (fields.find("btn_exit_os") != fields.end()) {
			g_gamecallback->exitToOS();
#ifndef __ANDROID__
			RenderingEngine::get_raw_device()->closeDevice();
#endif
			return;
		}

		if (fields.find("btn_change_password") != fields.end()) {
			g_gamecallback->changePassword();
			return;
		}
	}
};

struct LegacyDeathFormspecHandler : public TextDest
{
	LegacyDeathFormspecHandler(Client *client)
	{
		m_formname = "MT_DEATH_SCREEN";
		m_client = client;
	}

	void gotText(const StringMap &fields)
	{
		if (fields.find("quit") != fields.end())
			m_client->sendRespawnLegacy();
	}

	Client *m_client = nullptr;
};

/* Form update callback */

class NodeMetadataFormSource: public IFormSource
{
public:
	NodeMetadataFormSource(ClientMap *map, v3s16 p):
		m_map(map),
		m_p(p)
	{
	}
	const std::string &getForm() const
	{
		static const std::string empty_string = "";
		NodeMetadata *meta = m_map->getNodeMetadata(m_p);

		if (!meta)
			return empty_string;

		return meta->getString("formspec");
	}

	virtual std::string resolveText(const std::string &str)
	{
		NodeMetadata *meta = m_map->getNodeMetadata(m_p);

		if (!meta)
			return str;

		return meta->resolveString(str);
	}

	ClientMap *m_map;
	v3s16 m_p;
};

class PlayerInventoryFormSource: public IFormSource
{
public:
	PlayerInventoryFormSource(Client *client):
		m_client(client)
	{
	}

	const std::string &getForm() const
	{
		LocalPlayer *player = m_client->getEnv().getLocalPlayer();

		if (!player->inventory_formspec_override.empty())
			return player->inventory_formspec_override;

		return player->inventory_formspec;
	}

	Client *m_client;
};


//// GameFormSpec

void GameFormSpec::init(Client *client, RenderingEngine *rendering_engine, InputHandler *input)
{
	m_client = client;
	m_rendering_engine = rendering_engine;
	m_input = input;
	m_pause_script = std::make_unique<PauseMenuScripting>(client);
	m_pause_script->loadBuiltin();

	// Make sure any remaining game callback requests are cleared out.
	*g_gamecallback = MainGameCallback();
}

void GameFormSpec::deleteFormspec()
{
	if (m_formspec) {
		m_formspec->drop();
		m_formspec = nullptr;
	}
}

void GameFormSpec::reset()
{
	if (m_formspec)
		m_formspec->quitMenu();
	deleteFormspec();
}

bool GameFormSpec::handleEmptyFormspec(const std::string &formspec, const std::string &formname)
{
	if (formspec.empty()) {
		GUIModalMenu *menu = g_menumgr.tryGetTopMenu();
		if (menu && (formname.empty() || formname == menu->getName())) {
			// `m_formspec` will be fixed up in `GameFormSpec::update()`
			menu->quitMenu();
		}
		return true;
	}
	return false;
}

void GameFormSpec::showFormSpec(const std::string &formspec, const std::string &formname)
{
	if (handleEmptyFormspec(formspec, formname))
		return;

	FormspecFormSource *fs_src =
		new FormspecFormSource(formspec);
	TextDestPlayerInventory *txt_dst =
		new TextDestPlayerInventory(m_client, formname);

	// Replace the currently open formspec
	GUIFormSpecMenu::create(m_formspec, m_client, m_rendering_engine->get_gui_env(),
		fs_src, txt_dst, m_client->getFormspecPrepend(),
		m_client->getSoundManager());
	m_formspec->setName(formname);
}

void GameFormSpec::showCSMFormSpec(const std::string &formspec, const std::string &formname)
{
	if (handleEmptyFormspec(formspec, formname))
		return;

	FormspecFormSource *fs_src = new FormspecFormSource(formspec);
	LocalScriptingFormspecHandler *txt_dst =
		new LocalScriptingFormspecHandler(formname, m_client->getScript());

	GUIFormSpecMenu::create(m_formspec, m_client, m_rendering_engine->get_gui_env(),
			fs_src, txt_dst, m_client->getFormspecPrepend(),
			m_client->getSoundManager());
	m_formspec->setName(formname);
}

void GameFormSpec::showPauseMenuFormSpec(const std::string &formspec, const std::string &formname)
{
	// The pause menu env is a trusted context like the mainmenu env and provides
	// the in-game settings formspec.
	// Neither CSM nor the server must be allowed to mess with it.

	// If we send updated formspec contents, we can either (1) recycle the old
	// GUIFormSpecMenu or (2) close the old and open a new one. This is option 2.
	(void)handleEmptyFormspec("", formname);
	if (formspec.empty())
		return;

	FormspecFormSource *fs_src = new FormspecFormSource(formspec);
	LocalScriptingFormspecHandler *txt_dst =
		new LocalScriptingFormspecHandler(formname, m_pause_script.get());

	GUIFormSpecMenu *fs = nullptr;
	GUIFormSpecMenu::create(fs, m_client, m_rendering_engine->get_gui_env(),
			// Ignore formspec prepend.
			fs_src, txt_dst, "",
			m_client->getSoundManager());

	fs->setName(formname);
	fs->doPause = true;
	fs->drop(); // 1 reference held by `g_menumgr`
}

void GameFormSpec::showNodeFormspec(const std::string &formspec, const v3s16 &nodepos)
{
	infostream << "Launching custom inventory view" << std::endl;

	InventoryLocation inventoryloc;
	inventoryloc.setNodeMeta(nodepos);

	NodeMetadataFormSource *fs_src = new NodeMetadataFormSource(
		&m_client->getEnv().getClientMap(), nodepos);
	TextDest *txt_dst = new TextDestNodeMetadata(nodepos, m_client);

	GUIFormSpecMenu::create(m_formspec, m_client, m_rendering_engine->get_gui_env(),
		fs_src, txt_dst, m_client->getFormspecPrepend(),
		m_client->getSoundManager());

	m_formspec->setFormSpec(formspec, inventoryloc);
}

void GameFormSpec::showPlayerInventory(const std::string *fs_override)
{
	/*
	 * Don't permit to open inventory is CAO or player doesn't exists.
	 * This prevent showing an empty inventory at player load
	 */

	LocalPlayer *player = m_client->getEnv().getLocalPlayer();
	if (!player || !player->getCAO())
		return;

	infostream << "Game: Launching inventory" << std::endl;

	auto fs_src = std::make_unique<PlayerInventoryFormSource>(m_client);

	InventoryLocation inventoryloc;
	inventoryloc.setCurrentPlayer();

	if (fs_override) {
		// Temporary overwrite for this specific formspec.
		player->inventory_formspec_override = *fs_override;
	} else {
		// Show the regular inventory formspec
		player->inventory_formspec_override.clear();
	}

	// If prevented by Client-Side Mods
	if (m_client->modsLoaded() && m_client->getScript()->on_inventory_open(m_client->getInventory(inventoryloc)))
		return;

	// Empty formspec -> do not show.
	if (fs_src->getForm().empty())
		return;

	TextDest *txt_dst = new TextDestPlayerInventory(m_client);

	GUIFormSpecMenu::create(m_formspec, m_client, m_rendering_engine->get_gui_env(),
		fs_src.get(), txt_dst, m_client->getFormspecPrepend(),
		m_client->getSoundManager());

	m_formspec->setFormSpec(fs_src->getForm(), inventoryloc);
	fs_src.release(); // owned by GUIFormSpecMenu
}

// "lantern" UI theme: a compact column of buttons over the dimmed game and
// a small info card. The formspec is larger than any window, so it is scaled
// down to fill the screen (about 50 px per unit on a 1600x900 window).
void GameFormSpec::showPauseMenuLantern(const std::string &control_text)
{
	auto simple_singleplayer_mode = m_client->m_simple_singleplayer_mode;
	const std::string &address = m_client->getAddressName();
	const char *text = "#F3F1EC", *dim = "#A9A59C", *amber = "#F2A541";

	auto tex = [](const char *name) { return std::string(name); };
	auto style = [&](const std::string &names, const char *bg, const char *bg_hover,
			const char *color, bool bold) {
		// A state suffix binds to one selector only, so add it to each name.
		auto with_state = [&](const char *state) {
			std::string out;
			for (const std::string &n : str_split(names, ',')) {
				if (!out.empty())
					out += ",";
				out += n + state;
			}
			return out;
		};
		std::ostringstream st;
		st << "style[" << names << ";border=false;bgimg=" << tex(bg)
			<< ";bgimg_middle=10;padding=-10;bgcolor=#FFFFFF;textcolor=" << color
			<< (bold ? ";font=bold" : "") << "]"
			<< "style[" << with_state(":hovered") << ";bgimg=" << tex(bg_hover) << "]"
			<< "style[" << with_state(":pressed") << ";bgimg=lantern_button_pressed.png]";
		return st.str();
	};

	const float W = 32.0f, H = 18.0f;
	const float bx = 2.6f, bw = 6.0f, bh = 0.72f, gap = 0.1f;
	std::ostringstream os;
	// no_prepend: games' prepends (e.g. a background9) would cover the whole screen
	os << "formspec_version[6]size[" << W << "," << H << ",false]no_prepend[]padding[0,0]"
		<< "position[0.5,0.5]anchor[0.5,0.5]bgcolor["
		// the world behind is blurred when post-processing is on (see g_menu_blur)
		<< (g_settings->getBool("enable_post_processing") ? "#080B1150" : "#080B11B0") << ";true]";

	// Button column, vertically centered
	int n_buttons = 5 + (simple_singleplayer_mode ? 0 : 1);
#if !defined(__ANDROID__) && USE_SOUND
	n_buttons++;
#endif
	float y = (H - (n_buttons * (bh + gap) + 0.4f + 1.6f)) / 2.0f;

	os << "style_type[label;font=bold;font_size=*0.85;textcolor=" << amber << "]"
		<< "label[" << bx << "," << y + 0.2f << ";" << strgettext("P A U S E D") << "]"
		<< "style_type[label;font=bold;font_size=*1.9;textcolor=" << text << "]"
		<< "label[" << bx << "," << y + 0.95f << ";"
		<< (simple_singleplayer_mode ? strgettext("Singleplayer") :
			(address.empty() ? strgettext("Hosting server") : strgettext("Multiplayer")))
		<< "]style_type[label;font=;font_size=;textcolor=]";
	y += 1.6f;

	auto button = [&](const char *kind, const char *name, const std::string &label) {
		os << kind << "[" << bx << "," << y << ";" << bw << "," << bh << ";" << name << ";"
			<< label << "]";
		y += bh + gap;
	};

	os << style("btn_continue", "lantern_button_primary.png",
			"lantern_button_primary_hovered.png", "#1C1306", true);
	os << style("btn_change_password,btn_settings,btn_sound,btn_exit_menu",
			"lantern_button.png", "lantern_button_hovered.png", text, false);
	os << style("btn_exit_os", "lantern_button.png", "lantern_button_hovered.png", "#E58A7B", false);

	// TRANSLATORS: Pause menu button, try to keep the translation short
	button("button_exit", "btn_continue", strgettext("Continue"));
	if (!simple_singleplayer_mode)
		// TRANSLATORS: Pause menu button, try to keep the translation short
		button("button", "btn_change_password", strgettext("Change Password"));
	// TRANSLATORS: Try to keep the translation short
	button("button", "btn_settings", strgettext("Settings"));
#if !defined(__ANDROID__) && USE_SOUND
	// TRANSLATORS: Pause menu button, try to keep the translation short
	button("button", "btn_sound", strgettext("Sound Volume"));
#endif
	os << "box[" << bx << "," << y + 0.15f << ";" << bw << ",0.03;#FFFFFF1A]";
	y += 0.4f;
	// TRANSLATORS: Pause menu button, try to keep the translation short
	button("button_exit", "btn_exit_menu", strgettext("Exit to Menu"));
	// TRANSLATORS: Pause menu button, try to keep the translation short (OS = Operating System)
	button("button_exit", "btn_exit_os", strgettext("Exit to OS"));

	// Info card, bottom right
	std::ostringstream info;
	// TRANSLATORS: Game mode (server or singleplayer)
	info << strgettext("Mode") << ":  ";
	if (!simple_singleplayer_mode)
		info << (address.empty() ? strgettext("Hosting server") : strgettext("Remote server"));
	else
		info << strgettext("Singleplayer");
	int lines = 1;
	if (!simple_singleplayer_mode && address.empty()) {
		static const std::string on = strgettext("On");
		static const std::string off = strgettext("Off");
		if (g_settings->getBool("enable_damage")) {
			// TRANSLATORS: PvP = Player versus Player
			info << "\n" << strgettext("PvP") << ":  " << (g_settings->getBool("enable_pvp") ? on : off);
			lines++;
		}
		bool announced = g_settings->getBool("server_announce");
		info << "\n" << strgettext("Public") << ":  " << (announced ? on : off);
		lines++;
		std::string server_name = g_settings->get("server_name");
		str_formspec_escape(server_name);
		if (announced && !server_name.empty()) {
			info << "\n" << strgettext("Server Name") << ":  " << server_name;
			lines++;
		}
	}
	const float cw = 7.4f, ch = 1.3f + lines * 0.55f;
	const float cx = W - 2.6f - cw, cy = H - 2.2f - ch;
	os << "image[" << cx << "," << cy << ";" << cw << "," << ch << ";lantern_panel.png;16]"
		<< "style_type[label;font=bold;font_size=*0.8;textcolor=" << dim << "]"
		<< "label[" << cx + 0.45f << "," << cy + 0.5f << ";" << strgettext("THIS GAME") << "]"
		<< "style_type[label;font=;font_size=;textcolor=]"
		<< "style_type[textarea;textcolor=" << text << "]"
		<< "textarea[" << cx + 0.35f << "," << cy + 0.85f << ";" << cw - 0.7f << ","
		<< ch - 1.0f << ";;;" << info.str() << "]";

	if (!control_text.empty()) {
		os << "image[" << cx << ",1.5;" << cw << "," << cy - 2.0f << ";lantern_panel.png;16]"
			<< "textarea[" << cx + 0.35f << ",1.8;" << cw - 0.7f << "," << cy - 2.6f
			<< ";;;" << control_text << "]";
	}

	os << "style_type[label;font_size=*0.8;textcolor=" << dim << "]"
		<< "label[" << bx << "," << H - 1.4f << ";" << PROJECT_DISPLAY_NAME " " VERSION_STRING
		<< "  ·  " << strgettext("Esc to resume") << "]";

	FormspecFormSource *fs_src = new FormspecFormSource(os.str());
	HardcodedPauseFormspecHandler *txt_dst = new HardcodedPauseFormspecHandler();

	GUIFormSpecMenu::create(m_formspec, m_client, m_rendering_engine->get_gui_env(),
			fs_src, txt_dst, m_client->getFormspecPrepend(),
			m_client->getSoundManager());
	m_formspec->setFocus("btn_continue");
	// game will be paused in next step, if in singleplayer (see Game::m_is_paused)
	m_formspec->doPause = true;
}

#define SIZE_TAG "size[14.25,7.275,true]" // Fixed size (ignored in touchscreen mode)

void GameFormSpec::showPauseMenu()
{
	std::string control_text;

	if (g_touchcontrols) {
		control_text = strgettext("Controls:\n"
			"No menu open:\n"
			"- slide finger: look around\n"
			"- tap: place/punch/use (default)\n"
			"- long tap: dig/use (default)\n"
			"Menu/inventory open:\n"
			"- double tap (outside):\n"
			" --> close\n"
			"- touch stack, touch slot:\n"
			" --> move stack\n"
			"- touch&drag, tap 2nd finger\n"
			" --> place single item to slot\n"
			);
	}

	auto simple_singleplayer_mode = m_client->m_simple_singleplayer_mode;

	if (g_settings->get("ui_theme") != "classic") {
		showPauseMenuLantern(control_text);
		return;
	}

	const float button_height = 0.8f;
	const float spacing = 0.38f;
	float ypos = simple_singleplayer_mode ? 1.05f : 0.325f;
	std::ostringstream os;

	os << "formspec_version[2]" << SIZE_TAG;

	if (simple_singleplayer_mode) {
		os << "style_type[label;halign=center;valign=center]";
		os << "label[5.375,0;3.5," << ypos << ";" << strgettext("Game paused") << "]";
	}

	os << "container[5.375,0]";
	os << "button_exit[0," << ypos << ";3.5," << button_height << ";btn_continue;"
		// TRANSLATORS: Pause menu button, try to keep the translation short
		<< strgettext("Continue") << "]";

	if (!simple_singleplayer_mode) {
		os << "button[0," << (ypos += button_height + spacing) << ";3.5," << button_height << ";btn_change_password;"
			// TRANSLATORS: Pause menu button, try to keep the translation short
			<< strgettext("Change Password") << "]";
	}

	os << "button[0," << (ypos += button_height + spacing) << ";3.5," << button_height << ";btn_settings;"
		// TRANSLATORS: Try to keep the translation short
		<< strgettext("Settings") << "]";

#ifndef __ANDROID__
#if USE_SOUND
	os << "button[0," << (ypos += button_height + spacing) << ";3.5," << button_height << ";btn_sound;"
		// TRANSLATORS: Pause menu button, try to keep the translation short
		<< strgettext("Sound Volume") << "]";
#endif
#endif

	os << "button_exit[0," << (ypos += button_height + spacing) << ";3.5," << button_height << ";btn_exit_menu;"
		// TRANSLATORS: Pause menu button, try to keep the translation short
		<< strgettext("Exit to Menu") << "]";

	os << "button_exit[0," << (ypos += button_height + spacing) << ";3.5," << button_height << ";btn_exit_os;"
		// TRANSLATORS: Pause menu button, try to keep the translation short (OS = Operating System)
		<< strgettext("Exit to OS") << "]";

	os << "container_end[]";
	if (!control_text.empty()) {
		os << "textarea[9.25,0.8;4.625,6.1;;" << control_text << ";]";
	}
	os << "textarea[0.375,0.8;4.625,6.075;;" << PROJECT_DISPLAY_NAME " " VERSION_STRING "\n"
		<< "\n" <<  strgettext("Game info:") << "\n";

	const std::string &address = m_client->getAddressName();
	// TRANSLATORS: Game mode (server or singleplayer)
	os << strgettext("- Mode: ");
	if (!simple_singleplayer_mode) {
		if (address.empty())
			os << strgettext("Hosting server");
		else
			os << strgettext("Remote server");
	} else {
		os << strgettext("Singleplayer");
	}
	os << "\n";
	if (simple_singleplayer_mode || address.empty()) {
		static const std::string on = strgettext("On");
		static const std::string off = strgettext("Off");
		// Note: Status of enable_damage and creative_mode settings is intentionally
		// NOT shown here because the game might roll its own damage system and/or do
		// a per-player Creative Mode, in which case writing it here would mislead.
		bool damage = g_settings->getBool("enable_damage");
		const std::string &announced = g_settings->getBool("server_announce") ? on : off;
		if (!simple_singleplayer_mode) {
			if (damage) {
				const std::string &pvp = g_settings->getBool("enable_pvp") ? on : off;
				// TRANSLATORS: PvP = Player versus Player
				os << strgettext("- PvP: ") << pvp << "\n";
			}
			os << strgettext("- Public: ") << announced << "\n";
			std::string server_name = g_settings->get("server_name");
			str_formspec_escape(server_name);
			if (announced == on && !server_name.empty())
				os << strgettext("- Server Name: ") << server_name;

		}
	}
	os << ";]";

	/* Create menu */
	/* Note: FormspecFormSource and LocalFormspecHandler  *
	 * are deleted by guiFormSpecMenu                     */
	FormspecFormSource *fs_src = new FormspecFormSource(os.str());
	HardcodedPauseFormspecHandler *txt_dst = new HardcodedPauseFormspecHandler();

	GUIFormSpecMenu::create(m_formspec, m_client, m_rendering_engine->get_gui_env(),
			fs_src, txt_dst, m_client->getFormspecPrepend(),
			m_client->getSoundManager());
	m_formspec->setFocus("btn_continue");
	// game will be paused in next step, if in singleplayer (see Game::m_is_paused)
	m_formspec->doPause = true;
}

void GameFormSpec::showDeathFormspecLegacy()
{
	static std::string formspec_str =
		std::string("formspec_version[2]") +
		SIZE_TAG
		"bgcolor[#320000b4;true]"
		"style_type[label;halign=center;valign=center]"
		"label[5.375,1.85;3.5,0.8;" + gettext("You died") + "]"
		"button_exit[5.375,3.725;3.5,0.8;btn_respawn;" + gettext("Respawn") + "]"
		;

	/* Create menu */
	/* Note: FormspecFormSource and LocalFormspecHandler  *
	 * are deleted by guiFormSpecMenu                     */
	FormspecFormSource *fs_src = new FormspecFormSource(formspec_str);
	LegacyDeathFormspecHandler *txt_dst = new LegacyDeathFormspecHandler(m_client);

	GUIFormSpecMenu::create(m_formspec, m_client, m_rendering_engine->get_gui_env(),
		fs_src, txt_dst, m_client->getFormspecPrepend(),
		m_client->getSoundManager());
	m_formspec->setFocus("btn_respawn");
}

void GameFormSpec::update()
{
	/*
	   make sure menu is on top
	   1. Delete formspec menu reference if menu was removed
	   2. Else, make sure formspec menu is on top
	*/
	if (!m_formspec)
		return;

	if (m_formspec->getReferenceCount() == 1) {
		// See GUIFormSpecMenu::create what refcnt = 1 means
		this->deleteFormspec();
		return;
	}

	auto &loc = m_formspec->getFormspecLocation();
	if (loc.type == InventoryLocation::NODEMETA) {
		NodeMetadata *meta = m_client->getEnv().getClientMap().getNodeMetadata(loc.p);
		if (!meta || meta->getString("formspec").empty()) {
			m_formspec->quitMenu();
			return;
		}
	}

	if (isMenuActive())
		guiroot->bringToFront(m_formspec);
}

void GameFormSpec::disableDebugView()
{
	if (m_formspec) {
		m_formspec->setDebugView(false);
	}
}

/* returns false if game should exit, otherwise true
 */
bool GameFormSpec::handleCallbacks()
{
	auto texture_src = m_client->getTextureSource();

	if (g_gamecallback->disconnect_requested) {
		g_gamecallback->disconnect_requested = false;
		return false;
	}

	if (g_gamecallback->settings_requested) {
		m_pause_script->open_settings();
		g_gamecallback->settings_requested = false;
	}

	if (g_gamecallback->changepassword_requested) {
		(void)make_irr<GUIPasswordChange>(guienv, guiroot, -1,
				       &g_menumgr, m_client, texture_src);
		g_gamecallback->changepassword_requested = false;
	}

	if (g_gamecallback->changevolume_requested) {
		(void)make_irr<GUIVolumeChange>(guienv, guiroot, -1,
				     &g_menumgr, texture_src);
		g_gamecallback->changevolume_requested = false;
	}

	if (g_gamecallback->touchscreenlayout_requested) {
		(new GUITouchscreenLayout(guienv, guiroot, -1,
				     &g_menumgr, texture_src))->drop();
		g_gamecallback->touchscreenlayout_requested = false;
	}

	if (!g_gamecallback->show_open_url_dialog.empty()) {
		(void)make_irr<GUIOpenURLMenu>(guienv, guiroot, -1,
				 &g_menumgr, texture_src, g_gamecallback->show_open_url_dialog);
		g_gamecallback->show_open_url_dialog.clear();
	}

	return true;
}

#ifdef __ANDROID__
bool GameFormSpec::handleAndroidUIInput()
{
	// FIXME: m_formspec and this value are not in sync at all times.
	GUIModalMenu *menu = g_menumgr.tryGetTopMenu();
	if (menu) {
		menu->getAndroidUIInput();
		return true;
	}
	return false;
}
#endif
