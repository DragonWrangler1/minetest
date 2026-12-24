// Luanti
// SPDX-License-Identifier: LGPL-2.1-or-later

#include "taa.h"
#include "pipeline.h"
#include "client/camera.h"
#include "client/client.h"
#include "client/shader.h"
#include "constants.h"
#include "settings.h"
#include "irr_ptr.h"
#include <ICameraSceneNode.h>
#include <ISceneManager.h>
#include <IVideoDriver.h>
#include <map>

namespace {

struct TaaFrame
{
	bool active = false;      // TAA is in the pipeline
	bool jittered = false;    // projection offset this frame
	core::matrix4 saved_proj; // unjittered projection
	v2f jitter_ndc;           // this frame's offset, NDC units
	u32 index = 0;            // position in the jitter sequence

	// resolve uniforms
	core::matrix4 inv_view_proj;  // NDC -> camera-relative world (BS)
	core::matrix4 prev_view_proj; // camera-relative world -> previous NDC
	v3f camera_delta;             // camera motion since last frame (BS)
	float params[4] {};           // reset, jitter ndc xy, unused
	bool history_ok = false;
	double prev_cam[3] {};
	core::matrix4 prev_vp;
};

TaaFrame g_taa;

float halton(u32 i, u32 base)
{
	float f = 1.0f, r = 0.0f;
	while (i > 0) {
		f /= (float)base;
		r += f * (float)(i % base);
		i /= base;
	}
	return r;
}

class TaaUniformSetter : public IShaderUniformSetterRC
{
	CachedPixelShaderSetting<float, 16> m_inv_vp{"taaInvViewProj"};
	CachedPixelShaderSetting<float, 16> m_prev_vp{"taaPrevViewProj"};
	CachedPixelShaderSetting<float, 3> m_delta{"taaCameraDelta"};
	CachedPixelShaderSetting<float, 4> m_params{"taaParams"};

public:
	void onSetUniforms(video::IMaterialRendererServices *services) override
	{
		m_inv_vp.set(g_taa.inv_view_proj, services);
		m_prev_vp.set(g_taa.prev_view_proj, services);
		m_delta.set(g_taa.camera_delta, services);
		m_params.set(g_taa.params, services);
	}
};

u32 getTaaShader(IWritableShaderSource *ssrc, const std::string &name)
{
	static std::map<std::string, irr_ptr<TaaUniformSetter>> setters;
	auto &setter = setters[name];
	if (!setter)
		setter.reset(new TaaUniformSetter());
	return ssrc->getShader(name, ShaderConstants(),
			video::EMT_TRANSPARENT_ALPHA_CHANNEL_REF, setter.get());
}

/*
	Camera matrices for the reprojection (after the scene was drawn, so
	the projection is unjittered again).
*/
class TaaPrepareStep : public TrivialRenderStep
{
public:
	void run(PipelineContext &context) override
	{
		TaaFrame &f = g_taa;
		Camera *camera = context.client->getCamera();
		scene::ICameraSceneNode *node = camera->getCameraNode();

		// rotation-only view: everything relative to the camera position
		core::matrix4 view = node->getViewMatrix();
		view.setTranslation(v3f(0, 0, 0));
		core::matrix4 vp = node->getProjectionMatrix();
		vp *= view;
		vp.getInverse(f.inv_view_proj);

		v3f pos = node->getAbsolutePosition();
		v3s16 offset = camera->getOffset();
		double cam[3] = {
			pos.X + offset.X * (double)BS,
			pos.Y + offset.Y * (double)BS,
			pos.Z + offset.Z * (double)BS,
		};
		v3f delta((float)(cam[0] - f.prev_cam[0]), (float)(cam[1] - f.prev_cam[1]),
				(float)(cam[2] - f.prev_cam[2]));
		// teleports, respawns: start over
		bool ok = f.history_ok && delta.getLength() < 8.0f * BS;
		f.camera_delta = delta;
		f.prev_view_proj = ok ? f.prev_vp : vp;
		f.params[0] = ok ? 0.0f : 1.0f;
		f.params[1] = f.jittered ? f.jitter_ndc.X : 0.0f;
		f.params[2] = f.jittered ? f.jitter_ndc.Y : 0.0f;
		f.prev_vp = vp;
		std::copy(cam, cam + 3, f.prev_cam);
		f.history_ok = true;
	}
};

/*
	Full-screen pass with explicit filtering per input.
*/
class TaaPass : public RenderStep
{
public:
	TaaPass(u32 shader_id, const std::vector<u8> &inputs, const std::vector<bool> &bilinear) :
		m_shader_id(shader_id), m_inputs(inputs)
	{
		m_material.UseMipMaps = false;
		m_material.ZBuffer = video::ECFN_DISABLED;
		m_material.ZWriteEnable = video::EZW_OFF;
		m_material.BackfaceCulling = false;
		for (u32 k = 0; k < m_inputs.size(); ++k) {
			auto &l = m_material.TextureLayers[k];
			bool lin = k < bilinear.size() && bilinear[k];
			l.AnisotropicFilter = 0;
			l.MinFilter = lin ? video::ETMINF_LINEAR_MIPMAP_NEAREST : video::ETMINF_NEAREST_MIPMAP_NEAREST;
			l.MagFilter = lin ? video::ETMAGF_LINEAR : video::ETMAGF_NEAREST;
			l.TextureWrapU = video::ETC_CLAMP_TO_EDGE;
			l.TextureWrapV = video::ETC_CLAMP_TO_EDGE;
		}
	}

	void setRenderSource(RenderSource *source) override { m_source = source; }
	void setRenderTarget(RenderTarget *target) override { m_target = target; }
	void reset(PipelineContext &context) override {}

	void run(PipelineContext &context) override
	{
		if (m_target)
			m_target->activate(context);
		m_material.MaterialType = context.client->getShaderSource()->getShaderInfo(m_shader_id).material;
		for (u32 i = 0; i < m_inputs.size(); i++)
			m_material.TextureLayers[i].Texture = m_source->getTexture(m_inputs[i]);

		static const video::SColor color(0, 0, 0, 255);
		static const video::S3DVertex vertices[4] = {
			video::S3DVertex(1.0, -1.0, 0.0, 0.0, 0.0, -1.0, color, 1.0, 0.0),
			video::S3DVertex(-1.0, -1.0, 0.0, 0.0, 0.0, -1.0, color, 0.0, 0.0),
			video::S3DVertex(-1.0, 1.0, 0.0, 0.0, 0.0, -1.0, color, 0.0, 1.0),
			video::S3DVertex(1.0, 1.0, 0.0, 0.0, 0.0, -1.0, color, 1.0, 1.0),
		};
		static const u16 indices[6] = {0, 1, 2, 2, 3, 0};
		auto driver = context.device->getVideoDriver();
		driver->setMaterial(m_material);
		driver->drawVertexPrimitiveList(&vertices, 4, &indices, 2);
	}

private:
	u32 m_shader_id;
	std::vector<u8> m_inputs;
	RenderSource *m_source = nullptr;
	RenderTarget *m_target = nullptr;
	video::SMaterial m_material;
};

} // namespace

bool taaActive()
{
	return g_taa.active;
}

void taaDisable()
{
	g_taa.active = false;
	g_taa.history_ok = false;
}

bool taaJitterProjection(scene::ICameraSceneNode *camera, v2u32 size)
{
	TaaFrame &f = g_taa;
	f.jittered = false;
	if (!f.active || !camera || size.X == 0 || size.Y == 0)
		return false;
	// 8 point Halton (2, 3) sequence, centred on the pixel
	f.index = f.index % 8 + 1;
	// (+-0.35 px: smooths edges while keeping the pixel art crisp)
	v2f px((halton(f.index, 2) - 0.5f) * 0.7f, (halton(f.index, 3) - 0.5f) * 0.7f);
	f.jitter_ndc = v2f(2.0f * px.X / size.X, 2.0f * px.Y / size.Y);

	f.saved_proj = camera->getProjectionMatrix();
	core::matrix4 proj = f.saved_proj;
	// clip.x += z * M[8]; with w = z this shifts NDC by the offset
	proj[8] += f.jitter_ndc.X;
	proj[9] += f.jitter_ndc.Y;
	camera->setProjectionMatrix(proj, false);
	f.jittered = true;
	return true;
}

void taaRestoreProjection(scene::ICameraSceneNode *camera)
{
	if (g_taa.jittered && camera)
		camera->setProjectionMatrix(g_taa.saved_proj, false);
}

void addTemporalAA(RenderPipeline *pipeline, TextureBuffer *buffer, v2f scale,
		Client *client, u8 color_index, u8 depth_index, u8 free_index)
{
	auto driver = client->getSceneManager()->getVideoDriver();
	auto *ssrc = client->getShaderSource();

	const bool float_ok = driver->queryFeature(video::EVDF_RENDER_TO_FLOAT_TEXTURE) &&
		driver->queryTextureFormat(video::ECF_A16B16G16R16F);
	const auto format = float_ok ? video::ECF_A16B16G16R16F : video::ECF_A8R8G8B8;

	const u8 HIST = free_index;          // written this frame
	const u8 HIST_PREV = free_index + 1; // last frame's result
	buffer->setTexture(HIST, scale, "taa_history_a", format);
	buffer->setTexture(HIST_PREV, scale, "taa_history_b", format);

	g_taa.active = true;
	g_taa.history_ok = false;

	pipeline->addStep<TaaPrepareStep>();

	auto *resolve = pipeline->createOwned<TaaPass>(getTaaShader(ssrc, "taa_resolve"),
			std::vector<u8>{ color_index, depth_index, HIST_PREV },
			std::vector<bool>{ false, false, true });
	pipeline->addStep(resolve);
	resolve->setRenderSource(buffer);
	resolve->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, HIST));

	// back into the scene colour (sharpened a little), so that everything
	// after (reflections capture, bloom, exposure, tonemapping) sees it
	auto *copy = pipeline->createOwned<TaaPass>(getTaaShader(ssrc, "taa_copy"),
			std::vector<u8>{ HIST }, std::vector<bool>{ false });
	pipeline->addStep(copy);
	copy->setRenderSource(buffer);
	copy->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, color_index));

	pipeline->addStep<SwapTexturesStep>(buffer, HIST, HIST_PREV);
}
