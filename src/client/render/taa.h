// Luanti
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once

#include "irrlichttypes_bloated.h"

class RenderPipeline;
class TextureBuffer;
class Client;
#include <ICameraSceneNode.h>

/*
	Temporal anti-aliasing.

	The 3D scene is rendered with a sub-pixel offset that changes every
	frame (Halton sequence). The resolve pass reprojects last frame's result
	with the depth buffer and the camera motion, clamps it to the colours
	around the pixel (against ghosting) and blends in the new frame. Over a
	few frames this converges to a stable, supersampled image: edges and
	thin details (leaves, fences, far blocks, water glints) stop crawling.
*/

/// Whether TAA is part of the current pipeline (set when it is built).
bool taaActive();

/// Forget TAA (when a pipeline is built without it).
void taaDisable();

/// Offset the camera projection for this frame (before the scene is drawn);
/// `size` is the render target size in pixels. Returns whether it did.
bool taaJitterProjection(scene::ICameraSceneNode *camera, v2u32 size);

/// Undo taaJitterProjection (after the scene is drawn).
void taaRestoreProjection(scene::ICameraSceneNode *camera);

/**
 * Add the TAA resolve onto `color_index` of `buffer` (in place).
 * @param free_index first unused texture index; 2 are used.
 */
void addTemporalAA(RenderPipeline *pipeline, TextureBuffer *buffer, v2f scale,
		Client *client, u8 color_index, u8 depth_index, u8 free_index);
