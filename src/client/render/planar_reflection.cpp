// Luanti
// SPDX-License-Identifier: LGPL-2.1-or-later

#include "planar_reflection.h"
#include "plain.h"
#include "client/camera.h"
#include "client/client.h"
#include "client/clientmap.h"
#include "client/renderingengine.h"
#include "nodedef.h"
#include "settings.h"
#include <ISceneManager.h>
#include <ICameraSceneNode.h>
#include <SOverrideMaterial.h>
#include <algorithm>
#include <map>

PlanarReflectionState g_planar;

namespace {

/*
	Which water level to mirror: look along the view (horizontally) for the
	first water surfaces below the camera and take the most common level,
	the nearest on a tie. Returns false if no suitable water is in sight.
*/
bool findWaterPlane(Client *client, float &plane_y)
{
	Camera *camera = client->getCamera();
	v3f cam = camera->getPosition() / BS;
	v3f dir = camera->getDirection();
	// no water in view when looking far up
	if (dir.Y > 0.55f)
		return false;
	v2f h(dir.X, dir.Z);
	if (h.getLength() < 1e-3f)
		h = v2f(1.0f, 0.0f);
	h.normalize();

	ClientMap &map = client->getEnv().getClientMap();
	const NodeDefManager *ndef = client->ndef();
	const s16 y_start = (s16)std::floor(cam.Y + 0.5f);
	std::map<s16, int> votes;
	s16 nearest = 0;
	bool any = false;
	const v2f side(-h.Y, h.X);
	for (int i = 0; i <= 24; i++) {
		// a fan of columns along the view, a bit wider further away
		float dist = i * 2.0f;
		for (int lat = -1; lat <= 1; lat++) {
			if (lat != 0 && i < 4)
				continue;
			v2f p = v2f(cam.X, cam.Z) + h * dist + side * (lat * dist * 0.35f);
			s16 x = (s16)std::floor(p.X + 0.5f), z = (s16)std::floor(p.Y + 0.5f);
			for (s16 y = y_start; y > y_start - 48; y--) {
				bool valid;
				MapNode n = map.getNode(v3s16(x, y, z), &valid);
				if (!valid || n.getContent() == CONTENT_IGNORE)
					break;
				if (n.getContent() == CONTENT_AIR)
					continue;
				const ContentFeatures &f = ndef->get(n);
				if (f.isLiquidRender() && f.light_source == 0) {
					votes[y] += lat == 0 ? 2 : 1;
					if (!any)
						nearest = y;
					any = true;
				} else if (!f.walkable && f.drawtype != NDT_NORMAL) {
					// plants etc. over the water
					continue;
				}
				break;
			}
		}
	}
	if (!any)
		return false;
	s16 best = nearest;
	int best_votes = votes[nearest];
	for (auto &it : votes) {
		if (it.second > best_votes) {
			best = it.first;
			best_votes = it.second;
		}
	}
	// top of a water source
	float level = best + 0.5f;
	// the camera must be above the water
	if (cam.Y < level + 0.05f)
		return false;
	plane_y = level * BS;
	return true;
}

class PlanarReflectionStep : public RenderStep
{
	TextureBuffer *m_buffer;
	RenderTarget *m_target = nullptr;
	u8 m_color, m_depth;

public:
	PlanarReflectionStep(TextureBuffer *buffer, u8 color, u8 depth) :
		m_buffer(buffer), m_color(color), m_depth(depth) {}

	~PlanarReflectionStep()
	{
		g_planar = PlanarReflectionState();
	}

	void setRenderSource(RenderSource *) override {}
	void setRenderTarget(RenderTarget *target) override { m_target = target; }
	void reset(PipelineContext &) override {}

	void run(PipelineContext &context) override
	{
		g_planar.valid = false;
		float plane_y;
		if (!findWaterPlane(context.client, plane_y))
			return;

		Camera *camera = context.client->getCamera();
		scene::ICameraSceneNode *node = camera->getCameraNode();
		auto *smgr = context.device->getSceneManager();
		auto *driver = context.device->getVideoDriver();

		m_target->activate(context);

		// mirror the world at the water level (scene coordinates are
		// relative to the camera offset)
		float y_rel = plane_y - camera->getOffset().Y * BS;
		core::matrix4 mirror;
		mirror.setScale(v3f(1.0f, -1.0f, 1.0f));
		mirror.setTranslation(v3f(0.0f, 2.0f * y_rel, 0.0f));
		const core::matrix4 old_affector = node->getViewMatrixAffector();
		node->setViewMatrixAffector(mirror);

		// mirroring flips the winding of all triangles: don't cull faces
		video::SOverrideMaterial &om = driver->getOverrideMaterial();
		const video::SOverrideMaterial old_om = om;
		om.EnablePasses = 0xffff;
		om.EnableProps |= video::EMP_BACK_FACE_CULLING | video::EMP_FRONT_FACE_CULLING;
		om.Material.BackfaceCulling = false;
		om.Material.FrontfaceCulling = false;

		g_planar.rendering = true;
		g_planar.plane_y = plane_y;
		smgr->drawAll();
		g_planar.rendering = false;

		om = old_om;
		node->setViewMatrixAffector(old_affector);
		// (drawAll() recomputed the camera matrices with the mirror; the main
		// pass recomputes them again)

		g_planar.color = m_buffer->getTexture(m_color);
		g_planar.depth = m_buffer->getTexture(m_depth);
		g_planar.valid = g_planar.color && g_planar.depth;
	}
};

} // namespace

void addPlanarReflection(RenderPipeline *pipeline, Client *client, v2f scale)
{
	g_planar = PlanarReflectionState();
	if (!g_settings->getBool("enable_water_reflections") ||
			!g_settings->getBool("enable_planar_reflections"))
		return;

	auto *driver = client->getSceneManager()->getVideoDriver();
	auto *buffer = pipeline->createOwned<TextureBuffer>();
	const u8 COLOR = 0, DEPTH = 1;
	const float res = g_settings->getFloat("planar_reflection_resolution", 0.25f, 1.0f);
	buffer->setTexture(COLOR, scale * res, "planar_reflection", selectColorFormat(driver));
	buffer->setTexture(DEPTH, scale * res, "planar_reflection_depth", selectDepthFormat(driver));
	auto *step = pipeline->addStep<PlanarReflectionStep>(buffer, COLOR, DEPTH);
	step->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer,
			std::vector<u8> { COLOR }, DEPTH));
}
