// Luanti
// SPDX-License-Identifier: LGPL-2.1-or-later

#pragma once

#include "irrlichttypes_bloated.h"
#include <SColor.h>
#include <string>

class RenderPipeline;
class TextureBuffer;
class Client;

/*
	Raymarched volumetric clouds.

	The cloud parameters come from the regular `Clouds` scene node (which
	receives them from the server via `set_clouds`) and the sun/moon/sky
	colours from `Sky`. Both publish into this shared state every frame;
	the post-processing pipeline reads it.

	Rendering (all inside the post-processing pipeline, before bloom):
	  1. raymarch at reduced resolution with per-frame jitter
	  2. temporal reprojection + accumulation (also reduced resolution)
	  3. full-resolution composite onto the scene colour (+ cloud shadows)
*/
struct VolumetricCloudState
{
	// --- written by Clouds ---
	bool style_volumetric = false; // cloud_style == volumetric
	bool visible = false;          // clouds visible this frame
	float density = 0.0f;
	float height = 120.0f;         // nodes
	float thickness = 16.0f;       // nodes
	v2f origin;                    // wind offset, BS units
	v2f speed;                     // nodes per second
	video::SColorf color_bright;
	video::SColorf color_ambient;
	video::SColorf color_shadow;

	// --- written by Sky ---
	v3f sun_dir {0.0f, 1.0f, 0.0f};
	v3f moon_dir {0.0f, -1.0f, 0.0f};
	bool sun_visible = true;
	bool moon_visible = true;
	video::SColorf sky_color;      // zenith colour
	video::SColorf horizon_color;  // horizon / background colour
	video::SColorf cloud_color;    // Sky's cloud colour (day/night brightness)
	float time_brightness = 1.0f;

	// --- written by the render pipeline ---
	// Whether a pipeline with the volumetric pass exists. If not, Clouds
	// falls back to the classic mesh.
	bool pipeline_active = false;

	// Volumetric clouds replace the mesh clouds right now
	bool active() const { return pipeline_active && style_volumetric; }
};

VolumetricCloudState &getVolumetricCloudState();

/**
 * Whether the atmosphere passes below are wanted at all: volumetric clouds,
 * ground fog (morning mist) or the underwater medium.
 */
bool wantAtmospherePasses();

/**
 * The water around the camera, if the camera is in a liquid:
 * rgb = colour of the lit water (0..1, gamma), a = 1 + distance from the
 * camera up to the water surface (nodes). All 0 when not in a liquid.
 * @return whether the camera is in a liquid
 */
bool getUnderwaterColor(Client *client, float out[4]);

/**
 * Add the volumetric cloud passes to a post-processing pipeline.
 * The same passes also draw the ground fog (morning mist over rivers and
 * valleys, low cloud on mountains) and the water around the camera when it
 * is under water; each part only runs while it is needed.
 * Must be called after the 3D scene has been directed into
 * `color_index`/`depth_index` of `buffer`.
 *
 * @param free_index first unused texture index of `buffer`; 3 are used.
 */
void addVolumetricClouds(RenderPipeline *pipeline, TextureBuffer *buffer,
		v2f scale, Client *client, u8 color_index, u8 depth_index, u8 free_index);

/**
 * Texture index of the clouds' latest low resolution result (rgb = light,
 * a = transmittance) once the cloud passes of the frame have run.
 */
inline u8 volumetricCloudsResult(u8 free_index) { return free_index + 2; }

/**
 * A post-processing shader that samples the cloud result: compiled with
 * CLOUD_OCCLUSION, and gets the `cloudValid` uniform (0 when the clouds
 * did not render this frame, so the result is stale).
 */
u32 getCloudOccludedShader(Client *client, const std::string &name);
