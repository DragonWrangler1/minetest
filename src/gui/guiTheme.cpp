// Luanti
// SPDX-License-Identifier: LGPL-2.1-or-later

#include "guiTheme.h"
#include "settings.h"
#include "client/texturesource.h"
#include <IVideoDriver.h>
#include <ITexture.h>
#include <atomic>

namespace gui_theme
{

static std::atomic<bool> s_lantern{true};
static std::atomic<bool> s_initialized{false};

void update()
{
	s_lantern = g_settings->get("ui_theme") != "classic";
	s_initialized = true;
}

bool isLantern()
{
	if (!s_initialized)
		update();
	return s_lantern;
}

void drawNineSlice(video::IVideoDriver *driver, video::ITexture *tex,
		const core::rect<s32> &dest, s32 src_margin, s32 dst_margin,
		const core::rect<s32> *clip, video::SColor color)
{
	if (!tex)
		return;
	const core::dimension2du ts = tex->getOriginalSize();
	const s32 tw = ts.Width, th = ts.Height;
	// Don't let the corners overlap on small elements
	s32 dm = std::min(dst_margin,
			std::min(dest.getWidth(), dest.getHeight()) / 2);
	s32 sm = src_margin;
	if (dm <= 0)
		return;

	const s32 sx[4] = {0, sm, tw - sm, tw};
	const s32 sy[4] = {0, sm, th - sm, th};
	const s32 dx[4] = {dest.UpperLeftCorner.X, dest.UpperLeftCorner.X + dm,
			dest.LowerRightCorner.X - dm, dest.LowerRightCorner.X};
	const s32 dy[4] = {dest.UpperLeftCorner.Y, dest.UpperLeftCorner.Y + dm,
			dest.LowerRightCorner.Y - dm, dest.LowerRightCorner.Y};
	const video::SColor colors[4] = {color, color, color, color};

	for (int y = 0; y < 3; y++)
	for (int x = 0; x < 3; x++) {
		core::rect<s32> d(dx[x], dy[y], dx[x + 1], dy[y + 1]);
		if (d.getWidth() <= 0 || d.getHeight() <= 0)
			continue;
		core::rect<s32> s(sx[x], sy[y], sx[x + 1], sy[y + 1]);
		driver->draw2DImage(tex, d, s, clip, colors, true);
	}
}

video::ITexture *getTexture(ISimpleTextureSource *tsrc, const char *name)
{
	if (!tsrc)
		return nullptr;
	return tsrc->getTexture(name);
}

}
