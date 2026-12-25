// Luanti
// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2010-2013 celeron55, Perttu Ahola <celeron55@gmail.com>
// Copyright (C) 2017 numzero, Lobachevskiy Vitaliy <numzer0@yandex.ru>
// Copyright (C) 2020 appgurueu, Lars Mueller <appgurulars@gmx.de>

#include "secondstage.h"
#include "client/client.h"
#include "client/shader.h"
#include "settings.h"
#include "plain.h"
#include "volumetric_clouds.h"
#include "taa.h"
#include "client/camera.h"
#include <ISceneManager.h>
#include <ICameraSceneNode.h>

SceneCaptureState g_scene_capture;
bool g_menu_blur = false;

void MenuBlurStep::setRenderTarget(RenderTarget *target)
{
	m_output = target;
	m_present->setRenderTarget(target);
}

void MenuBlurStep::run(PipelineContext &context)
{
	if (!g_menu_blur) {
		m_merge->setRenderTarget(m_output);
		m_merge->run(context);
		return;
	}
	m_merge->setRenderTarget(m_merge_texture);
	m_merge->run(context);
	for (PostProcessingStep *step : m_blur)
		step->run(context);
	m_present->run(context);
}
RefractionCaptureState g_refraction;

RefractionSetupStep::~RefractionSetupStep()
{
	g_refraction = RefractionCaptureState();
}

void RefractionSetupStep::run(PipelineContext &context)
{
	// (runs after the 3D scene, for the next frame: the render targets live
	// as long as the pipeline, their textures are updated on activation)
	g_refraction.src = m_src->getIrrRenderTarget(context);
	g_refraction.dst = m_dst->getIrrRenderTarget(context);
	g_refraction.texture = m_buffer->getTexture(m_index);
	g_refraction.valid = false;
}

PostProcessingStep::PostProcessingStep(u32 _shader_id, const std::vector<u8> &_texture_map) :
	shader_id(_shader_id), texture_map(_texture_map)
{
	assert(texture_map.size() <= video::MATERIAL_MAX_TEXTURES);
	configureMaterial();
}

void PostProcessingStep::configureMaterial()
{
	material.UseMipMaps = false;
	material.ZBuffer = video::ECFN_LESSEQUAL;
	material.ZWriteEnable = video::EZW_ON;
	for (u32 k = 0; k < texture_map.size(); ++k) {
		material.TextureLayers[k].AnisotropicFilter = 0;
		material.TextureLayers[k].MinFilter = video::ETMINF_NEAREST_MIPMAP_NEAREST;
		material.TextureLayers[k].MagFilter = video::ETMAGF_NEAREST;
		material.TextureLayers[k].TextureWrapU = video::ETC_CLAMP_TO_EDGE;
		material.TextureLayers[k].TextureWrapV = video::ETC_CLAMP_TO_EDGE;
	}
}

void PostProcessingStep::setRenderSource(RenderSource *_source)
{
	source = _source;
}

void PostProcessingStep::setRenderTarget(RenderTarget *_target)
{
	target = _target;
}

void PostProcessingStep::reset(PipelineContext &context)
{
}

void PostProcessingStep::run(PipelineContext &context)
{
	if (target)
		target->activate(context);

	// attach the shader
	material.MaterialType = context.client->getShaderSource()->getShaderInfo(shader_id).material;

	auto driver = context.device->getVideoDriver();

	for (u32 i = 0; i < texture_map.size(); i++)
		material.TextureLayers[i].Texture = source->getTexture(texture_map[i]);

	static const video::SColor color = video::SColor(0, 0, 0, 255);
	static const video::S3DVertex vertices[4] = {
			video::S3DVertex(1.0, -1.0, 0.0, 0.0, 0.0, -1.0,
					color, 1.0, 0.0),
			video::S3DVertex(-1.0, -1.0, 0.0, 0.0, 0.0, -1.0,
					color, 0.0, 0.0),
			video::S3DVertex(-1.0, 1.0, 0.0, 0.0, 0.0, -1.0,
					color, 0.0, 1.0),
			video::S3DVertex(1.0, 1.0, 0.0, 0.0, 0.0, -1.0,
					color, 1.0, 1.0),
	};
	static const u16 indices[6] = {0, 1, 2, 2, 3, 0};
	driver->setMaterial(material);
	driver->drawVertexPrimitiveList(&vertices, 4, &indices, 2);
}

void PostProcessingStep::setBilinearFilter(u8 index, bool value)
{
	assert(index < video::MATERIAL_MAX_TEXTURES);
	material.TextureLayers[index].MinFilter = value ? video::ETMINF_LINEAR_MIPMAP_NEAREST : video::ETMINF_NEAREST_MIPMAP_NEAREST;
	material.TextureLayers[index].MagFilter = value ? video::ETMAGF_LINEAR : video::ETMAGF_NEAREST;
}

SceneCaptureStep::SceneCaptureStep(u32 shader_id, const std::vector<u8> &texture_map,
		TextureBuffer *_buffer, u8 _target_index) :
	PostProcessingStep(shader_id, texture_map), buffer(_buffer), target_index(_target_index)
{
	g_scene_capture.valid = false;
}

SceneCaptureStep::~SceneCaptureStep()
{
	g_scene_capture.texture = nullptr;
	g_scene_capture.valid = false;
}

void SceneCaptureStep::reset(PipelineContext &context)
{
	// Runs after the texture buffer was reset. If the capture texture was
	// (re)created, e.g. on window resize, the old pointer is stale and the
	// new texture has no content yet.
	video::ITexture *tex = buffer->getTexture(target_index);
	if (tex != g_scene_capture.texture) {
		g_scene_capture.texture = tex;
		g_scene_capture.valid = false;
	}
}

void SceneCaptureStep::run(PipelineContext &context)
{
	PostProcessingStep::run(context);

	// Remember with which camera the capture was taken so that the next
	// frame can reproject into it.
	auto *camera = context.client->getCamera();
	auto *node = camera->getCameraNode();
	g_scene_capture.view_proj = node->getProjectionMatrix();
	g_scene_capture.view_proj *= node->getViewMatrix();
	g_scene_capture.camera_offset = intToFloat(camera->getOffset(), BS);
	g_scene_capture.texture = buffer->getTexture(target_index);
	g_scene_capture.valid = g_scene_capture.texture != nullptr;
}

RenderStep *addPostProcessing(RenderPipeline *pipeline, RenderStep *previousStep, v2f scale, Client *client)
{
	auto buffer = pipeline->createOwned<TextureBuffer>();
	auto driver = client->getSceneManager()->getVideoDriver();

	// configure texture formats
	video::ECOLOR_FORMAT color_format = selectColorFormat(driver);
	video::ECOLOR_FORMAT depth_format = selectDepthFormat(driver);

	verbosestream << "addPostProcessing(): color = "
		<< video::ColorFormatName(color_format) << ", depth = "
		<< video::ColorFormatName(depth_format) << std::endl;

	// init post-processing buffer
	static const u8 TEXTURE_COLOR = 0;
	static const u8 TEXTURE_DEPTH = 1;
	static const u8 TEXTURE_BLOOM = 2;
	static const u8 TEXTURE_EXPOSURE_1 = 3;
	static const u8 TEXTURE_EXPOSURE_2 = 4;
	static const u8 TEXTURE_FXAA = 5;
	static const u8 TEXTURE_VOLUME = 6;

	static const u8 TEXTURE_MSAA_COLOR = 7;
	static const u8 TEXTURE_MSAA_DEPTH = 8;

	static const u8 TEXTURE_SSR_CAPTURE = 33;
	static const u8 TEXTURE_SSAO = 34;
	static const u8 TEXTURE_TAA = 35; // 35..36
	static const u8 TEXTURE_REFRACT = 37;
	static const u8 TEXTURE_MENU_FULL = 38;
	static const u8 TEXTURE_MENU_A = 39;
	static const u8 TEXTURE_MENU_B = 40;

	static const u8 TEXTURE_SCALE_DOWN = 10;
	static const u8 TEXTURE_SCALE_UP = 20;
	static const u8 TEXTURE_CLOUDS = 30; // 30..32

	// because bloom_format is floating point
	const bool bloom_available = driver->queryFeature(video::EVDF_RENDER_TO_FLOAT_TEXTURE);
	const bool enable_bloom = g_settings->getBool("enable_bloom") && bloom_available;
	const bool enable_volumetric_light = g_settings->getBool("enable_volumetric_lighting") && enable_bloom;
	const bool enable_auto_exposure = g_settings->getBool("enable_auto_exposure") && bloom_available;
	if (g_settings->getBool("enable_bloom") && !bloom_available) {
		warningstream << "Ignoring configured bloom since it's not supported by "
			"the current video driver." << std::endl;
	}
	if (g_settings->getBool("enable_auto_exposure") && !bloom_available) {
		warningstream << "Ignoring configured auto exposure since it's not supported by "
			"the current video driver." << std::endl;
	}

	verbosestream << "addPostProcessing(): bloom = "
		<< enable_bloom << (enable_volumetric_light ? " + volumetric" : "")
		<< ", exposure = " << enable_auto_exposure << std::endl;

	const std::string antialiasing = g_settings->get("antialiasing");
	const u16 antialiasing_scale = MYMAX(2, g_settings->getU16("fsaa"));

	// This code only deals with MSAA in combination with post-processing. MSAA without
	// post-processing works via a flag at OpenGL context creation instead.
	// To make MSAA work with post-processing, we need multisample texture support,
	// which has higher OpenGL (ES) version requirements.
	// Note: This is not about renderbuffer objects, but about textures,
	// since that's what we use and what Irrlicht allows us to use.

	const bool msaa_available = driver->queryFeature(video::EVDF_TEXTURE_MULTISAMPLE);
	const bool enable_msaa = antialiasing == "fsaa" && msaa_available;
	if (antialiasing == "fsaa" && !msaa_available) {
		warningstream << "Ignoring configured FSAA since it's not supported in "
			"combination with post-processing by the current video driver." << std::endl;
	}

	const bool enable_ssaa = antialiasing == "ssaa";
	const bool enable_fxaa = g_settings->getBool("fxaa");

	verbosestream << "addPostProcessing(): AA = "
		<< (enable_msaa ? "msaa" : enable_ssaa ? "ssaa" : "none")
		<< " " << antialiasing_scale << "x" << (enable_fxaa ? " + fxaa" : "") << std::endl;

	// Super-sampling is simply rendering into a larger texture.
	// Downscaling is done by the final step when rendering to the screen.
	if (enable_ssaa) {
		scale *= antialiasing_scale;
	}

	if (enable_msaa) {
		buffer->setTexture(TEXTURE_MSAA_COLOR, scale, "3d_render_msaa", color_format, false, antialiasing_scale);
		buffer->setTexture(TEXTURE_MSAA_DEPTH, scale, "3d_depthmap_msaa", depth_format, false, antialiasing_scale);
	}

	buffer->setTexture(TEXTURE_COLOR, scale, "3d_render", color_format);
	buffer->setTexture(TEXTURE_EXPOSURE_1, core::dimension2du(1,1), "exposure_1", color_format, /*clear:*/ true);
	buffer->setTexture(TEXTURE_EXPOSURE_2, core::dimension2du(1,1), "exposure_2", color_format, /*clear:*/ true);
	buffer->setTexture(TEXTURE_DEPTH, scale, "3d_depthmap", depth_format);

	// attach buffer to the previous step
	TextureBufferOutput *scene_target;
	if (enable_msaa) {
		TextureBufferOutput *msaa = pipeline->createOwned<TextureBufferOutput>(buffer, std::vector<u8> { TEXTURE_MSAA_COLOR }, TEXTURE_MSAA_DEPTH);
		previousStep->setRenderTarget(msaa);
		scene_target = msaa;
		TextureBufferOutput *normal = pipeline->createOwned<TextureBufferOutput>(buffer, std::vector<u8> { TEXTURE_COLOR }, TEXTURE_DEPTH);
		pipeline->addStep<ResolveMSAAStep>(msaa, normal);
	} else {
		scene_target = pipeline->createOwned<TextureBufferOutput>(buffer, std::vector<u8> { TEXTURE_COLOR }, TEXTURE_DEPTH);
		previousStep->setRenderTarget(scene_target);
	}

	// Water refraction: a copy of the scene without the water
	if (g_settings->getBool("enable_water_reflections") &&
			g_settings->getBool("enable_water_refraction")) {
		buffer->setTexture(TEXTURE_REFRACT, scale, "refraction", color_format);
		auto *copy = pipeline->createOwned<TextureBufferOutput>(buffer, TEXTURE_REFRACT);
		pipeline->addStep(pipeline->createOwned<RefractionSetupStep>(
				scene_target, copy, buffer, TEXTURE_REFRACT));
	}

	// Volumetric clouds are drawn onto the scene before any other effect,
	// so bloom, exposure and tonemapping apply to them as well.
	// (the same passes draw the ground fog and the water around the camera)
	if (wantAtmospherePasses())
		addVolumetricClouds(pipeline, buffer, scale, client, TEXTURE_COLOR, TEXTURE_DEPTH, TEXTURE_CLOUDS);

	// Temporal anti-aliasing: resolve the jittered scene (clouds included)
	// before reflections capture it and before bloom/exposure/tonemapping.
	if (g_settings->getBool("enable_taa"))
		addTemporalAA(pipeline, buffer, scale, client, TEXTURE_COLOR, TEXTURE_DEPTH, TEXTURE_TAA);
	else
		taaDisable();

	// shared variables
	u32 shader_id;

	// Full resolution copy of the scene + linear depth for screen-space
	// reflections on water. Sampled by the liquid shaders in the next frame.
	const bool enable_ssr = g_settings->getBool("enable_water_reflections") &&
			g_settings->getBool("enable_ssr") && bloom_available;
	if (enable_ssr) {
		buffer->setTexture(TEXTURE_SSR_CAPTURE, scale, "ssr_capture", video::ECF_A16B16G16R16F);
		shader_id = client->getShaderSource()->getShaderRaw("scene_capture");
		auto step = pipeline->createOwned<SceneCaptureStep>(shader_id,
				std::vector<u8> { TEXTURE_COLOR, TEXTURE_DEPTH }, buffer, TEXTURE_SSR_CAPTURE);
		pipeline->addStep(step);
		step->setBilinearFilter(0, true);
		step->setRenderSource(buffer);
		step->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, TEXTURE_SSR_CAPTURE));
	}

	// Half resolution screen-space ambient occlusion, applied in the final pass
	const bool enable_ssao = g_settings->getBool("enable_ssao");
	if (enable_ssao) {
		buffer->setTexture(TEXTURE_SSAO, scale * 0.5f, "ssao", video::ECF_A8R8G8B8);
		shader_id = client->getShaderSource()->getShaderRaw("ssao");
		auto step = pipeline->addStep<PostProcessingStep>(shader_id, std::vector<u8> { TEXTURE_DEPTH });
		step->setRenderSource(buffer);
		step->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, TEXTURE_SSAO));
	}

	// Number of mipmap levels of the bloom downsampling texture
	// (this affects the bloom strength, so don't blindly change it)
	const u8 MIPMAP_LEVELS = 4;

	// color_format can be a normalized integer format, but bloom requires
	// values outside of [0,1] so this needs to be a different one.
	const auto bloom_format = video::ECF_A16B16G16R16F;

	// post-processing stage

	u8 source = TEXTURE_COLOR;

	// common downsampling step for bloom or autoexposure
	if (enable_bloom || enable_auto_exposure) {

		v2f downscale = scale * 0.5f;
		for (u8 i = 0; i < MIPMAP_LEVELS; i++) {
			buffer->setTexture(TEXTURE_SCALE_DOWN + i, downscale, std::string("downsample") + std::to_string(i), bloom_format);
			if (enable_bloom)
				buffer->setTexture(TEXTURE_SCALE_UP + i, downscale, std::string("upsample") + std::to_string(i), bloom_format);
			downscale *= 0.5f;
		}

		if (enable_bloom) {
			buffer->setTexture(TEXTURE_BLOOM, scale, "bloom", bloom_format);

			// get bright spots
			u32 shader_id = client->getShaderSource()->getShaderRaw("extract_bloom");
			RenderStep *extract_bloom = pipeline->addStep<PostProcessingStep>(shader_id, std::vector<u8> { source, TEXTURE_EXPOSURE_1 });
			extract_bloom->setRenderSource(buffer);
			extract_bloom->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, TEXTURE_BLOOM));
			source = TEXTURE_BLOOM;
		}

		u8 downsample_start = 0;
		if (enable_volumetric_light) {
			// The volumetric pass is expensive (a raymarch per target pixel)
			// and its output only reaches the screen through the blur of the
			// bloom chain, whose first target is half resolution anyway. So
			// with performance_tradeoffs enabled, render it directly into the
			// first downsample target and skip the then-redundant first
			// bloom_downsample step.
			const bool half_res = g_settings->getFlag("performance_tradeoffs");

			// Volumetric clouds don't write depth: give the rays the clouds'
			// transmittance (latest temporal history, alpha) so that clouds
			// in front of the sun block them.
			const bool cloud_occlusion = g_settings->get("cloud_style") == "volumetric";
			shader_id = cloud_occlusion ? getCloudOccludedShader(client, "volumetric_light")
					: client->getShaderSource()->getShaderRaw("volumetric_light");
			std::vector<u8> vl_inputs { source, TEXTURE_DEPTH };
			if (cloud_occlusion)
				vl_inputs.push_back(volumetricCloudsResult(TEXTURE_CLOUDS));
			auto volume = pipeline->addStep<PostProcessingStep>(shader_id, vl_inputs);
			volume->setRenderSource(buffer);
			if (cloud_occlusion)
				volume->setBilinearFilter(2, true);
			if (half_res) {
				// Only the color input is minified; depth stays unfiltered
				// because the shader does exact comparisons against 1.0.
				volume->setBilinearFilter(0, true);
				volume->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, TEXTURE_SCALE_DOWN));
				source = TEXTURE_SCALE_DOWN;
				downsample_start = 1;
			} else {
				buffer->setTexture(TEXTURE_VOLUME, scale, "volume", bloom_format);
				volume->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, TEXTURE_VOLUME));
				source = TEXTURE_VOLUME;
			}
		}

		// downsample
		shader_id = client->getShaderSource()->getShaderRaw("bloom_downsample");
		for (u8 i = downsample_start; i < MIPMAP_LEVELS; i++) {
			auto step = pipeline->addStep<PostProcessingStep>(shader_id, std::vector<u8> { source });
			step->setRenderSource(buffer);
			step->setBilinearFilter(0, true);
			step->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, TEXTURE_SCALE_DOWN + i));
			source = TEXTURE_SCALE_DOWN + i;
		}
	}

	// Bloom pt 2
	if (enable_bloom) {
		// upsample
		shader_id = client->getShaderSource()->getShaderRaw("bloom_upsample");
		for (u8 i = MIPMAP_LEVELS - 1; i > 0; i--) {
			auto step = pipeline->addStep<PostProcessingStep>(shader_id, std::vector<u8> { u8(TEXTURE_SCALE_DOWN + i - 1), source });
			step->setRenderSource(buffer);
			step->setBilinearFilter(0, true);
			step->setBilinearFilter(1, true);
			step->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, u8(TEXTURE_SCALE_UP + i - 1)));
			source = TEXTURE_SCALE_UP + i - 1;
		}
	}

	// Dynamic Exposure pt2
	if (enable_auto_exposure) {
		shader_id = client->getShaderSource()->getShaderRaw("update_exposure");
		auto update_exposure = pipeline->addStep<PostProcessingStep>(shader_id, std::vector<u8> { TEXTURE_EXPOSURE_1, u8(TEXTURE_SCALE_DOWN + MIPMAP_LEVELS - 1) });
		update_exposure->setBilinearFilter(1, true);
		update_exposure->setRenderSource(buffer);
		update_exposure->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, TEXTURE_EXPOSURE_2));
	}

	// FXAA
	u8 final_stage_source = TEXTURE_COLOR;

	if (enable_fxaa) {
		final_stage_source = TEXTURE_FXAA;

		buffer->setTexture(TEXTURE_FXAA, scale, "fxaa", color_format);
		shader_id = client->getShaderSource()->getShaderRaw("fxaa");
		PostProcessingStep *effect = pipeline->createOwned<PostProcessingStep>(shader_id, std::vector<u8> { TEXTURE_COLOR });
		pipeline->addStep(effect);
		effect->setBilinearFilter(0, true);
		effect->setRenderSource(buffer);
		effect->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, TEXTURE_FXAA));
	}

	// final merge
	shader_id = client->getShaderSource()->getShaderRaw("second_stage");
	std::vector<u8> final_textures { final_stage_source, TEXTURE_SCALE_UP, TEXTURE_EXPOSURE_2 };
	if (enable_ssao)
		final_textures.push_back(TEXTURE_SSAO);
	PostProcessingStep *effect = pipeline->createOwned<PostProcessingStep>(shader_id, final_textures);
	if (enable_ssaa)
		effect->setBilinearFilter(0, true);
	effect->setBilinearFilter(1, true);
	if (enable_ssao)
		effect->setBilinearFilter(3, true);
	effect->setRenderSource(buffer);

	// Blurred scene behind the pause menu (only drawn while it is open)
	MenuBlurStep *menu_blur;
	{
		buffer->setTexture(TEXTURE_MENU_FULL, scale, "menu_blur_full", color_format);
		buffer->setTexture(TEXTURE_MENU_A, scale * 0.25f, "menu_blur_a", color_format);
		buffer->setTexture(TEXTURE_MENU_B, scale * 0.25f, "menu_blur_b", color_format);
		auto *shaders = client->getShaderSource();
		auto make = [&](const char *name, u8 from, u8 to) {
			auto *step = pipeline->createOwned<PostProcessingStep>(shaders->getShaderRaw(name),
					std::vector<u8> { from });
			step->setBilinearFilter(0, true);
			step->setRenderSource(buffer);
			if (to != 255)
				step->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, to));
			return step;
		};
		std::vector<PostProcessingStep *> blur {
			make("menu_blur_down", TEXTURE_MENU_FULL, TEXTURE_MENU_A),
			make("menu_blur_h", TEXTURE_MENU_A, TEXTURE_MENU_B),
			make("menu_blur_v", TEXTURE_MENU_B, TEXTURE_MENU_A),
			make("menu_blur_h", TEXTURE_MENU_A, TEXTURE_MENU_B),
			make("menu_blur_v", TEXTURE_MENU_B, TEXTURE_MENU_A),
		};
		PostProcessingStep *present = make("menu_blur_present", TEXTURE_MENU_A, 255);
		menu_blur = pipeline->createOwned<MenuBlurStep>(effect,
				pipeline->createOwned<TextureBufferOutput>(buffer, TEXTURE_MENU_FULL), blur, present);
		pipeline->addStep(menu_blur);
	}

	if (enable_auto_exposure) {
		pipeline->addStep<SwapTexturesStep>(buffer, TEXTURE_EXPOSURE_1, TEXTURE_EXPOSURE_2);
	}

	return menu_blur;
}

void ResolveMSAAStep::run(PipelineContext &context)
{
	context.device->getVideoDriver()->blitRenderTarget(msaa_fbo->getIrrRenderTarget(context),
			target_fbo->getIrrRenderTarget(context));
}
