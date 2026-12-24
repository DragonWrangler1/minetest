// Luanti
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once

#include "pipeline.h"

/*
	Planar water reflections

	Before the main 3D pass, the scene is drawn once more, mirrored at the
	level of the water surface the camera looks at, into a reduced resolution
	texture. Water at that level samples it at its own screen position (the
	mirrored image lines up with the reflection), so it reflects everything
	in view of the mirrored camera: the faces of nodes that face away from the
	player, and things beyond the edges of the screen, which screen-space
	reflections can't show. Water at other levels keeps the screen-space
	reflections.
*/
struct PlanarReflectionState
{
	// the textures hold this frame's reflection (sampled by the water)
	bool valid = false;
	// the mirrored scene is being drawn right now (shaders clip below the plane)
	bool rendering = false;
	// water surface level, world y in BS units (camera offset not applied)
	float plane_y = 0.0f;
	video::ITexture *color = nullptr;
	video::ITexture *depth = nullptr;
};

extern PlanarReflectionState g_planar;

/**
 * Add the planar reflection pass to a pipeline, before the 3D scene step.
 * Does nothing unless enabled in the settings.
 */
void addPlanarReflection(RenderPipeline *pipeline, Client *client, v2f scale);
