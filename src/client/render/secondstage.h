// Luanti
// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright (C) 2010-2013 celeron55, Perttu Ahola <celeron55@gmail.com>
// Copyright (C) 2017 numzero, Lobachevskiy Vitaliy <numzer0@yandex.ru>

#pragma once
#include "pipeline.h"

/**
 *  Step to apply post-processing filter to the rendered image
 */
class PostProcessingStep : public RenderStep
{
public:
	/**
	 * Construct a new PostProcessingStep object
	 *
	 * @param shader_id ID of the shader in IShaderSource
	 * @param texture_map Map of textures to be chosen from the render source
	 */
	PostProcessingStep(u32 shader_id, const std::vector<u8> &texture_map);


	void setRenderSource(RenderSource *source) override;
	void setRenderTarget(RenderTarget *target) override;
	void reset(PipelineContext &context) override;
	void run(PipelineContext &context) override;

	/**
	 * Configure bilinear filtering for a specific texture layer
	 *
	 * @param index Index of the texture layer
	 * @param value true to enable the bilinear filter, false to disable
	 */
	void setBilinearFilter(u8 index, bool value);
private:
	u32 shader_id;
	std::vector<u8> texture_map;
	RenderSource *source { nullptr };
	RenderTarget *target { nullptr };
	video::SMaterial material;

	void configureMaterial();
};


/**
 * True while the scene should be shown blurred (the pause menu is open).
 * Set by the game each frame before rendering.
 */
extern bool g_menu_blur;

/**
 * Wraps the final post-processing merge. Normally the merge draws straight to
 * the output; while g_menu_blur is set it draws into a texture instead, which
 * is downsampled, blurred and then drawn to the output.
 */
class MenuBlurStep : public RenderStep
{
public:
	MenuBlurStep(PostProcessingStep *merge, RenderTarget *merge_texture,
			const std::vector<PostProcessingStep *> &blur, PostProcessingStep *present) :
		m_merge(merge), m_merge_texture(merge_texture), m_blur(blur), m_present(present)
	{}

	void setRenderSource(RenderSource *source) override {}
	void setRenderTarget(RenderTarget *target) override;
	void run(PipelineContext &context) override;

private:
	PostProcessingStep *m_merge;
	RenderTarget *m_merge_texture;
	std::vector<PostProcessingStep *> m_blur;
	PostProcessingStep *m_present;
	RenderTarget *m_output { nullptr };
};

class ResolveMSAAStep : public TrivialRenderStep
{
public:
	ResolveMSAAStep(TextureBufferOutput *_msaa_fbo, TextureBufferOutput *_target_fbo) :
			msaa_fbo(_msaa_fbo), target_fbo(_target_fbo) {};
	void run(PipelineContext &context) override;

private:
	TextureBufferOutput *msaa_fbo;
	TextureBufferOutput *target_fbo;
};


/**
 * Copy of the previous frame (rgb = scene color,
 * a = linear view depth in nodes) used by screen-space water reflections.
 * Written by SceneCaptureStep after the 3D scene has been drawn and sampled
 * by the liquid shaders in the next frame.
 */
struct SceneCaptureState {
	video::ITexture *texture = nullptr;
	// projection * view of the frame the capture was taken from
	core::matrix4 view_proj;
	// camera offset (BS units) at capture time
	v3f camera_offset;
	bool valid = false;
};
extern SceneCaptureState g_scene_capture;

/**
 * Water refraction: when the map's transparent pass begins, the scene drawn
 * so far (sky, terrain, objects; no water) is copied from `src` into `dst`,
 * whose colour texture the water shader samples with a ripple offset.
 */
struct RefractionCaptureState {
	video::IRenderTarget *src = nullptr;
	video::IRenderTarget *dst = nullptr;
	video::ITexture *texture = nullptr;
	bool valid = false; // copied this frame
};
extern RefractionCaptureState g_refraction;

/// Keeps g_refraction pointing at the current 3D render target and copy
class RefractionSetupStep : public TrivialRenderStep
{
public:
	RefractionSetupStep(TextureBufferOutput *src, TextureBufferOutput *dst,
			TextureBuffer *buffer, u8 index) :
		m_src(src), m_dst(dst), m_buffer(buffer), m_index(index) {}
	~RefractionSetupStep();
	void run(PipelineContext &context) override;
private:
	TextureBufferOutput *m_src, *m_dst;
	TextureBuffer *m_buffer;
	u8 m_index;
};

class SceneCaptureStep : public PostProcessingStep
{
public:
	SceneCaptureStep(u32 shader_id, const std::vector<u8> &texture_map,
			TextureBuffer *buffer, u8 target_index);
	~SceneCaptureStep();
	void reset(PipelineContext &context) override;
	void run(PipelineContext &context) override;
private:
	TextureBuffer *buffer;
	u8 target_index;
};

RenderStep *addPostProcessing(RenderPipeline *pipeline, RenderStep *previousStep, v2f scale, Client *client);
