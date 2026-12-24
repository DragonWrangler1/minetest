// Luanti
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once

#include "irrlichttypes.h"
#include <SColor.h>
#include <rect.h>

namespace video {
	class ITexture;
	class IVideoDriver;
}
class ISimpleTextureSource;

/*
 * Engine-wide UI theme ("ui_theme" setting).
 *
 * The "lantern" theme only changes *defaults*: anything a game, server or
 * mod styles explicitly (style[], bgcolor[], listcolors[], hotbar images, ...)
 * keeps winning. Nothing here affects the network protocol.
 */
namespace gui_theme
{

// Re-reads the "ui_theme" setting. Cheap; called on settings change.
void update();

bool isLantern();

// Palette of the "lantern" theme
namespace lantern
{
	const video::SColor text(255, 243, 241, 236);
	const video::SColor text_muted(255, 201, 197, 188);
	const video::SColor amber(255, 242, 165, 65);
	const video::SColor amber_light(255, 255, 226, 184);
	const video::SColor cyan(255, 111, 211, 224);
	const video::SColor glass(200, 12, 14, 18);
	const video::SColor slot(26, 255, 255, 255);
	const video::SColor slot_hovered(60, 255, 255, 255);
}

/*
 * Draws `tex` as a 9-slice image. `src_margin` is the size of the corners in
 * texture pixels, `dst_margin` their size on screen (to allow scaling them
 * with the GUI scale). The texture is tinted by `color`.
 */
void drawNineSlice(video::IVideoDriver *driver, video::ITexture *tex,
		const core::rect<s32> &dest, s32 src_margin, s32 dst_margin,
		const core::rect<s32> *clip, video::SColor color = video::SColor(0xFFFFFFFF));

// Returns a texture from textures/base/pack (or a texture pack overriding it)
video::ITexture *getTexture(ISimpleTextureSource *tsrc, const char *name);

}
