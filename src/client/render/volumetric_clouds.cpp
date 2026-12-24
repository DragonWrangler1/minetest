// Luanti
// SPDX-License-Identifier: LGPL-2.1-or-later

#include "volumetric_clouds.h"
#include "pipeline.h"
#include "client/camera.h"
#include "client/client.h"
#include "client/clientenvironment.h"
#include "client/localplayer.h"
#include "client/clientmap.h"
#include "client/shader.h"
#include "mapblock.h"
#include "nodedef.h"
#include "constants.h"
#include "log.h"
#include "settings.h"
#include "irr_ptr.h"
#include "porting.h"
#include <IImage.h>
#include <ISceneManager.h>
#include <ICameraSceneNode.h>
#include <algorithm>
#include <cmath>
#include <mutex>
#include <numeric>
#include <thread>

/*
	Shared state
*/

static VolumetricCloudState g_volumetric_cloud_state;

VolumetricCloudState &getVolumetricCloudState()
{
	return g_volumetric_cloud_state;
}

/*
	Precomputed noise

	1) A tileable 64^3 RGBA noise volume, stored as an 8x8 atlas of 64x64
	   slices, each with a one texel wrap-around border so that hardware
	   bilinear filtering works across the tile edge. The shader does the
	   filtering between slices.
	     R: Perlin-Worley (base cloud shape)
	     G, B, A: inverted Worley at 4, 8, 16 cells (FBM detail/erosion)
	2) A tileable 512^2 "weather map" covering 4096x4096 nodes:
	     R: cloud coverage (histogram-equalised so that the server's
	        `density` maps linearly onto sky coverage)
	     G: cloud type (0 = flat stratocumulus, 1 = towering cumulus)
	     B: per-cloud density variation
	     A: large scale weather regime (clear sky .. overcast), equalised
*/

namespace {

constexpr int NOISE_N = 64;
constexpr int ATLAS_TILES = 8; // 8x8 = 64 slices
constexpr int TILE = NOISE_N + 2;
constexpr int ATLAS = TILE * ATLAS_TILES; // 528
constexpr int WEATHER_N = 512;

// Must match the shaders. All periods divide WEATHER_PERIOD so the camera
// position can be wrapped by it without any visible seam.
constexpr double WEATHER_PERIOD = 4096.0; // nodes

inline u32 hash_u32(u32 x)
{
	x ^= x >> 16;
	x *= 0x7feb352dU;
	x ^= x >> 15;
	x *= 0x846ca68bU;
	x ^= x >> 16;
	return x;
}

inline u32 hash3i(int x, int y, int z, u32 seed)
{
	return hash_u32((u32)x * 73856093U ^ hash_u32((u32)y * 19349663U ^
			hash_u32((u32)z * 83492791U ^ seed)));
}

inline float hashf(u32 h)
{
	return (h & 0xffffffU) / 16777216.0f;
}

inline int wrapi(int v, int period)
{
	int r = v % period;
	return r < 0 ? r + period : r;
}

inline float fade(float t)
{
	return t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f);
}

inline float lerpf(float a, float b, float t)
{
	return a + (b - a) * t;
}

// Inverted Worley F1 in [0,1], 1 at the feature points. p in [0,1)^3
float worley3(float x, float y, float z, int cells, u32 seed)
{
	float px = x * cells, py = y * cells, pz = z * cells;
	int ix = (int)std::floor(px), iy = (int)std::floor(py), iz = (int)std::floor(pz);
	float best = 1e9f;
	for (int dz = -1; dz <= 1; dz++)
	for (int dy = -1; dy <= 1; dy++)
	for (int dx = -1; dx <= 1; dx++) {
		int cx = ix + dx, cy = iy + dy, cz = iz + dz;
		u32 h = hash3i(wrapi(cx, cells), wrapi(cy, cells), wrapi(cz, cells), seed);
		float fx = cx + hashf(h);
		h = hash_u32(h);
		float fy = cy + hashf(h);
		h = hash_u32(h);
		float fz = cz + hashf(h);
		float d2 = (fx - px) * (fx - px) + (fy - py) * (fy - py) + (fz - pz) * (fz - pz);
		best = std::min(best, d2);
	}
	return 1.0f - std::min(std::sqrt(best), 1.0f);
}

inline float grad3(u32 h, float x, float y, float z)
{
	switch (h % 12) {
	case 0: return x + y;
	case 1: return -x + y;
	case 2: return x - y;
	case 3: return -x - y;
	case 4: return x + z;
	case 5: return -x + z;
	case 6: return x - z;
	case 7: return -x - z;
	case 8: return y + z;
	case 9: return -y + z;
	case 10: return y - z;
	default: return -y - z;
	}
}

// Tileable gradient noise, roughly [-1,1]. p in [0,1)^3
float perlin3(float x, float y, float z, int period, u32 seed)
{
	float px = x * period, py = y * period, pz = z * period;
	int ix = (int)std::floor(px), iy = (int)std::floor(py), iz = (int)std::floor(pz);
	float fx = px - ix, fy = py - iy, fz = pz - iz;
	auto g = [&](int dx, int dy, int dz) {
		u32 h = hash3i(wrapi(ix + dx, period), wrapi(iy + dy, period),
				wrapi(iz + dz, period), seed);
		return grad3(h, fx - dx, fy - dy, fz - dz);
	};
	float u = fade(fx), v = fade(fy), w = fade(fz);
	float x00 = lerpf(g(0, 0, 0), g(1, 0, 0), u);
	float x10 = lerpf(g(0, 1, 0), g(1, 1, 0), u);
	float x01 = lerpf(g(0, 0, 1), g(1, 0, 1), u);
	float x11 = lerpf(g(0, 1, 1), g(1, 1, 1), u);
	return lerpf(lerpf(x00, x10, v), lerpf(x01, x11, v), w);
}

float perlinFbm3(float x, float y, float z, int period, int octaves, u32 seed)
{
	float sum = 0, amp = 1, norm = 0;
	for (int i = 0; i < octaves; i++) {
		sum += perlin3(x, y, z, period, seed + i * 1013) * amp;
		norm += amp;
		amp *= 0.5f;
		period *= 2;
	}
	return sum / norm;
}

// 2D variants (z = 0 slice of a 3D noise is fine and still tiles in x/y)
float perlinFbm2(float x, float y, int period, int octaves, u32 seed)
{
	return perlinFbm3(x, y, 0.37f, period, octaves, seed);
}

float worley2(float x, float y, int cells, u32 seed)
{
	float px = x * cells, py = y * cells;
	int ix = (int)std::floor(px), iy = (int)std::floor(py);
	float best = 1e9f;
	for (int dy = -1; dy <= 1; dy++)
	for (int dx = -1; dx <= 1; dx++) {
		int cx = ix + dx, cy = iy + dy;
		u32 h = hash3i(wrapi(cx, cells), wrapi(cy, cells), 0, seed);
		float fx = cx + hashf(h);
		float fy = cy + hashf(hash_u32(h));
		best = std::min(best, (fx - px) * (fx - px) + (fy - py) * (fy - py));
	}
	return 1.0f - std::min(std::sqrt(best), 1.0f);
}

inline float clamp01(float v)
{
	return v < 0.f ? 0.f : (v > 1.f ? 1.f : v);
}

// Stretch values to the full [0,1] range
void normalize(std::vector<float> &v)
{
	auto mm = std::minmax_element(v.begin(), v.end());
	float lo = *mm.first, hi = *mm.second;
	float scale = hi > lo ? 1.0f / (hi - lo) : 1.0f;
	for (float &f : v)
		f = (f - lo) * scale;
}

// Make the value distribution uniform (rank / N)
void equalize(std::vector<float> &v)
{
	std::vector<u32> idx(v.size());
	std::iota(idx.begin(), idx.end(), 0);
	std::sort(idx.begin(), idx.end(), [&](u32 a, u32 b) { return v[a] < v[b]; });
	for (size_t i = 0; i < idx.size(); i++)
		v[idx[i]] = (float)i / (float)(idx.size() - 1);
}

inline u8 to8(float f)
{
	return (u8)std::lround(clamp01(f) * 255.0f);
}

struct CloudNoiseData
{
	std::vector<u32> atlas;   // ATLAS * ATLAS, A8R8G8B8
	std::vector<u32> weather; // WEATHER_N^2, A8R8G8B8
};

const CloudNoiseData &getCloudNoise()
{
	static CloudNoiseData data;
	static std::once_flag once;
	std::call_once(once, [] {
		u64 t0 = porting::getTimeMs();
		const size_t vox = NOISE_N * NOISE_N * NOISE_N;
		std::vector<float> ch[4];
		for (auto &c : ch)
			c.resize(vox);

		auto work = [&](int z_begin, int z_end) {
			for (int z = z_begin; z < z_end; z++)
			for (int y = 0; y < NOISE_N; y++)
			for (int x = 0; x < NOISE_N; x++) {
				float fx = (x + 0.5f) / NOISE_N, fy = (y + 0.5f) / NOISE_N,
					fz = (z + 0.5f) / NOISE_N;
				size_t i = ((size_t)z * NOISE_N + y) * NOISE_N + x;
				// Perlin-Worley: billowy Perlin, dilated by Worley FBM
				float pf = clamp01(perlinFbm3(fx, fy, fz, 4, 4, 11) * 0.7f + 0.5f);
				float wf = worley3(fx, fy, fz, 4, 21) * 0.625f +
					worley3(fx, fy, fz, 8, 22) * 0.25f +
					worley3(fx, fy, fz, 16, 23) * 0.125f;
				ch[0][i] = clamp01(pf * 0.5f + wf * 0.5f + (pf * wf - 0.25f) * 0.5f);
				ch[1][i] = worley3(fx, fy, fz, 4, 31);
				ch[2][i] = worley3(fx, fy, fz, 8, 32);
				ch[3][i] = worley3(fx, fy, fz, 16, 33);
			}
		};
		unsigned nthreads = std::max(1U, std::min(8U, std::thread::hardware_concurrency()));
		std::vector<std::thread> threads;
		int per = (NOISE_N + nthreads - 1) / nthreads;
		for (unsigned t = 0; t < nthreads; t++) {
			int zb = t * per, ze = std::min(NOISE_N, (int)(t + 1) * per);
			if (zb < ze)
				threads.emplace_back(work, zb, ze);
		}
		for (auto &t : threads)
			t.join();
		for (auto &c : ch)
			normalize(c);

		// Pack into the padded atlas
		data.atlas.assign(ATLAS * ATLAS, 0);
		for (int z = 0; z < NOISE_N; z++) {
			int tx = (z % ATLAS_TILES) * TILE, ty = (z / ATLAS_TILES) * TILE;
			for (int y = -1; y <= NOISE_N; y++)
			for (int x = -1; x <= NOISE_N; x++) {
				int sx = wrapi(x, NOISE_N), sy = wrapi(y, NOISE_N);
				size_t i = ((size_t)z * NOISE_N + sy) * NOISE_N + sx;
				video::SColor c(to8(ch[3][i]), to8(ch[0][i]), to8(ch[1][i]), to8(ch[2][i]));
				data.atlas[(size_t)(ty + y + 1) * ATLAS + (tx + x + 1)] = c.color;
			}
		}

		// Weather map
		const size_t wn = WEATHER_N * WEATHER_N;
		std::vector<float> cov(wn), type(wn), var(wn), regime(wn);
		for (int y = 0; y < WEATHER_N; y++)
		for (int x = 0; x < WEATHER_N; x++) {
			float fx = (x + 0.5f) / WEATHER_N, fy = (y + 0.5f) / WEATHER_N;
			size_t i = (size_t)y * WEATHER_N + x;
			// Large scale cloud fields broken into clumps
			float p = perlinFbm2(fx, fy, 16, 5, 101);
			float w = worley2(fx, fy, 48, 102) * 0.6f + worley2(fx, fy, 96, 103) * 0.4f;
			cov[i] = p * 0.65f + w * 0.35f;
			type[i] = perlinFbm2(fx, fy, 8, 3, 104);
			var[i] = perlinFbm2(fx, fy, 32, 3, 105);
			// ~1400 node weather systems, gently domain-warped so they
			// don't look like plain blobs
			float wx = perlinFbm2(fx, fy, 6, 2, 107) * 0.08f;
			float wy = perlinFbm2(fx, fy, 6, 2, 108) * 0.08f;
			regime[i] = perlinFbm2(fx + wx, fy + wy, 5, 4, 106);
		}
		equalize(cov);
		equalize(regime);
		normalize(type);
		normalize(var);
		data.weather.resize(wn);
		for (size_t i = 0; i < wn; i++)
			data.weather[i] = video::SColor(to8(regime[i]), to8(cov[i]), to8(type[i]), to8(var[i])).color;

		infostream << "Volumetric clouds: generated noise in "
			<< (porting::getTimeMs() - t0) << " ms" << std::endl;
	});
	return data;
}

/*
	Per-frame uniform values, shared by the three cloud shaders
*/
struct CloudFrameUniforms
{
	bool run = false;
	core::matrix4 inv_view_proj;  // NDC -> camera-relative world (BS units)
	core::matrix4 prev_view_proj; // camera-relative world -> previous NDC
	v3f camera;                   // camera in wrapped cloud space (nodes)
	v3f camera_delta;             // camera motion in cloud space (BS units)
	float layer[4] {};            // bottom, top, coverage, frame
	v3f light_dir {0, 1, 0};
	v3f light_color;
	v3f ambient_top;
	v3f ambient_bottom;
	v3f horizon;
	float misc[4] {};             // opacity, history blend, shadow strength, sun visibility
	float lowres_texel[2] {};
	float variation[4] {};        // variation amount, weather phase, wind dir xz
	float scroll[4] {};           // detail noise scroll, cirrus scroll (noise uv)
	float storm[4] {};            // giant cumulus amount, top (layer thicknesses), time (s), unused
	float evolve[4] {};           // layer boil, tower boil (noise uv), unused
	float weather[4] {};          // rain, lightning flash, unused

	// Ground fog (morning mist, mountain fog)
	bool fog = false;
	float fog_params[4] {};       // valley/river amount, mountain amount, mountain base, top (y)
	float fog_field[4] {};        // base y, field size (nodes), slab floor y, slab ceiling y
	float fog_camera[4] {};       // camera x, z in the field, camera y, time (s)

	// Water around the camera
	bool underwater = false;
	float uw_color[4] {};         // lit water colour, 1 + distance up to the surface
	float uw_light[4] {};         // refracted light direction (up), shaft strength
	float uw_camera[4] {};        // camera position mod 64 nodes, time (s)
};

CloudFrameUniforms g_frame;

class CloudUniformSetter : public IShaderUniformSetterRC
{
	CachedPixelShaderSetting<float, 16> m_inv_vp{"cloudInvViewProj"};
	CachedPixelShaderSetting<float, 16> m_prev_vp{"cloudPrevViewProj"};
	CachedPixelShaderSetting<float, 3> m_camera{"cloudCamera"};
	CachedPixelShaderSetting<float, 3> m_camera_delta{"cloudCameraDelta"};
	CachedPixelShaderSetting<float, 4> m_layer{"cloudLayer"};
	CachedPixelShaderSetting<float, 3> m_light_dir{"cloudLightDir"};
	CachedPixelShaderSetting<float, 3> m_light_color{"cloudLightColor"};
	CachedPixelShaderSetting<float, 3> m_ambient_top{"cloudAmbientTop"};
	CachedPixelShaderSetting<float, 3> m_ambient_bottom{"cloudAmbientBottom"};
	CachedPixelShaderSetting<float, 3> m_horizon{"cloudHorizon"};
	CachedPixelShaderSetting<float, 4> m_misc{"cloudMisc"};
	CachedPixelShaderSetting<float, 2> m_texel{"cloudLowResTexel"};
	CachedPixelShaderSetting<float, 4> m_variation{"cloudVariation"};
	CachedPixelShaderSetting<float, 4> m_scroll{"cloudScroll"};
	CachedPixelShaderSetting<float, 4> m_storm{"cloudStorm"};
	CachedPixelShaderSetting<float, 4> m_evolve{"cloudEvolve"};
	CachedPixelShaderSetting<float, 4> m_weather{"cloudWeather"};
	CachedPixelShaderSetting<float, 1> m_valid{"cloudValid"};
	CachedPixelShaderSetting<float, 4> m_fog_params{"fogParams"};
	CachedPixelShaderSetting<float, 4> m_fog_field{"fogField"};
	CachedPixelShaderSetting<float, 4> m_fog_camera{"fogCamera"};
	CachedPixelShaderSetting<float, 4> m_uw_color{"uwColor"};
	CachedPixelShaderSetting<float, 4> m_uw_light{"uwLight"};
	CachedPixelShaderSetting<float, 4> m_uw_camera{"uwCamera"};

public:
	void onSetUniforms(video::IMaterialRendererServices *services) override
	{
		const CloudFrameUniforms &f = g_frame;
		m_inv_vp.set(f.inv_view_proj, services);
		m_prev_vp.set(f.prev_view_proj, services);
		m_camera.set(f.camera, services);
		m_camera_delta.set(f.camera_delta, services);
		m_layer.set(f.layer, services);
		m_light_dir.set(f.light_dir, services);
		m_light_color.set(f.light_color, services);
		m_ambient_top.set(f.ambient_top, services);
		m_ambient_bottom.set(f.ambient_bottom, services);
		m_horizon.set(f.horizon, services);
		m_misc.set(f.misc, services);
		m_texel.set(f.lowres_texel, services);
		m_variation.set(f.variation, services);
		m_scroll.set(f.scroll, services);
		m_storm.set(f.storm, services);
		m_evolve.set(f.evolve, services);
		m_weather.set(f.weather, services);
		// (for passes outside the cloud pipeline: is this frame's history current?)
		float valid = f.run ? 1.0f : 0.0f;
		m_valid.set(&valid, services);
		m_fog_params.set(f.fog_params, services);
		m_fog_field.set(f.fog_field, services);
		m_fog_camera.set(f.fog_camera, services);
		m_uw_color.set(f.uw_color, services);
		m_uw_light.set(f.uw_light, services);
		m_uw_camera.set(f.uw_camera, services);
	}
};

/*
	Ground fog field

	Where mist can settle: a coarse map of the loaded terrain around the
	camera, built from the client map a few block columns per frame.
	128x128 cells of 4x4 nodes (512 nodes across), RGBA8, heights in steps
	of 2 nodes above `base_y`:
	  R: ground height (solid ground or water surface)
	  G: open water nearby (rivers, lakes), spread out a little
	  B: level of that water
	  A: ground height smoothed over ~40 nodes (valleys are below it,
	     mountains rise above their surroundings)
*/
class GroundFogField
{
public:
	static constexpr int N = 128;          // cells per side
	static constexpr int CELL = 4;         // nodes per cell
	static constexpr int SIZE = N * CELL;  // nodes per side
	static constexpr int S = SIZE / 2;     // samples per side (every 2 nodes)
	static constexpr int RANGE = 255 * 2;  // encodable height range (nodes)

	video::ITexture *texture = nullptr;
	// describes the uploaded texture
	bool valid = false;
	v2s32 origin;          // world node position of the field corner (x, z)
	float base_y = 0.0f;   // height encoded as 0
	float floor_y = 0.0f;  // lowest fog bottom in the field
	float ceil_y = 0.0f;   // highest river/valley fog top in the field
	float max_ground = -1e9f; // highest smoothed ground (mountains)

	void destroy(video::IVideoDriver *driver)
	{
		if (texture && driver)
			driver->removeTexture(texture);
		texture = nullptr;
		valid = false;
	}

	void update(Client *client, video::IVideoDriver *driver, v3f cam)
	{
		const u64 now = porting::getTimeMs();
		if (!m_scanning) {
			v2s32 o = wantedOrigin(cam);
			bool moved = !valid || o != origin ||
				std::fabs(cam.Y - (base_y + RANGE / 2)) > 64.0f;
			// rescan from time to time to follow the map loading in
			if (moved || now - m_scan_start > (valid ? 3000U : 500U)) {
				m_scanning = true;
				m_scan_origin = o;
				m_scan_base = std::floor(cam.Y) - RANGE / 2;
				m_row = 0;
				m_scan_start = now;
				m_ground.assign(S * S, NAN);
				m_water.assign(S * S, NAN);
			}
		}
		if (!m_scanning)
			return;

		// two rows of block columns per frame: a full scan takes 16 frames
		const int bcols = SIZE / MAP_BLOCKSIZE;
		for (int k = 0; k < 2 && m_row < bcols; k++, m_row++) {
			for (int bc = 0; bc < bcols; bc++)
				scanBlockColumn(client, bc, m_row);
		}
		if (m_row >= bcols) {
			m_scanning = false;
			finish(driver);
		}
	}

private:
	bool m_scanning = false;
	v2s32 m_scan_origin;
	float m_scan_base = 0.0f;
	int m_row = 0;
	u64 m_scan_start = 0;
	// per sample: top of the ground / water surface (NAN = none found)
	std::vector<float> m_ground, m_water;

	static v2s32 wantedOrigin(v3f cam)
	{
		// recentre in 64 node steps
		s32 cx = (s32)std::floor(cam.X / 64.0f) * 64 + 32;
		s32 cz = (s32)std::floor(cam.Z / 64.0f) * 64 + 32;
		return v2s32(cx - SIZE / 2, cz - SIZE / 2);
	}

	// Sample the 8x8 columns (every 2 nodes) of one block column, from the
	// top of the height range down to the first ground or water surface.
	void scanBlockColumn(Client *client, int bcx, int bcz)
	{
		Map &map = client->getEnv().getMap();
		const NodeDefManager *ndef = client->ndef();
		const s16 bx = (m_scan_origin.X + bcx * MAP_BLOCKSIZE) / MAP_BLOCKSIZE;
		const s16 bz = (m_scan_origin.Y + bcz * MAP_BLOCKSIZE) / MAP_BLOCKSIZE;
		const s32 y_top = (s32)m_scan_base + RANGE;
		const s32 y_bottom = (s32)m_scan_base;
		const s16 by_top = getContainerPos(y_top, MAP_BLOCKSIZE);
		const s16 by_bottom = getContainerPos(y_bottom, MAP_BLOCKSIZE);

		constexpr int C = MAP_BLOCKSIZE / 2; // 8 sampled columns per axis
		bool done[C * C] = {};
		int remaining = C * C;
		for (s16 by = by_top; by >= by_bottom && remaining > 0; by--) {
			MapBlock *block = map.getBlockNoCreateNoEx(v3s16(bx, by, bz));
			if (!block || block->isAir())
				continue;
			s32 y0 = by * MAP_BLOCKSIZE;
			int ly_top = std::min(MAP_BLOCKSIZE - 1, y_top - y0);
			int ly_bottom = std::max(0, y_bottom - y0);
			for (int i = 0; i < C * C; i++) {
				if (done[i])
					continue;
				int lx = (i % C) * 2, lz = (i / C) * 2;
				for (int ly = ly_top; ly >= ly_bottom; ly--) {
					MapNode n = block->getNodeNoCheck(lx, ly, lz);
					content_t c = n.getContent();
					if (c == CONTENT_AIR || c == CONTENT_IGNORE)
						continue;
					const ContentFeatures &f = ndef->get(n);
					float top = y0 + ly + 0.5f;
					size_t si = (size_t)(bcz * C + i / C) * S + (bcx * C + i % C);
					if (f.liquid_type != LIQUID_NONE) {
						// (not lava and other glowing liquids)
						if (f.light_source > 0)
							break;
						m_water[si] = top;
						m_ground[si] = top;
					} else if (f.walkable && (f.drawtype == NDT_NORMAL ||
							f.drawtype == NDT_NODEBOX)) {
						m_ground[si] = top;
					} else {
						// plants, leaves etc.: mist flows through them
						continue;
					}
					done[i] = true;
					remaining--;
					break;
				}
			}
		}
	}

	// Separable box blur of v weighted by w. Returns the weighted means;
	// wsum receives the mean weights.
	static void blur(const std::vector<float> &v, const std::vector<float> &w,
			int r, std::vector<float> &out, std::vector<float> *wsum = nullptr)
	{
		std::vector<float> tv(N * N), tw(N * N);
		for (int z = 0; z < N; z++)
		for (int x = 0; x < N; x++) {
			float a = 0, b = 0;
			for (int d = -r; d <= r; d++) {
				int xx = core::clamp(x + d, 0, N - 1);
				a += v[z * N + xx] * w[z * N + xx];
				b += w[z * N + xx];
			}
			tv[z * N + x] = a;
			tw[z * N + x] = b;
		}
		out.resize(N * N);
		if (wsum)
			wsum->resize(N * N);
		const float norm = 1.0f / ((2 * r + 1) * (2 * r + 1));
		for (int z = 0; z < N; z++)
		for (int x = 0; x < N; x++) {
			float a = 0, b = 0;
			for (int d = -r; d <= r; d++) {
				int zz = core::clamp(z + d, 0, N - 1);
				a += tv[zz * N + x];
				b += tw[zz * N + x];
			}
			out[z * N + x] = b > 1e-6f ? a / b : 0.0f;
			if (wsum)
				(*wsum)[z * N + x] = b * norm;
		}
	}

	void finish(video::IVideoDriver *driver)
	{
		const float y_max = m_scan_base + RANGE;
		std::vector<float> ground(N * N), known(N * N), wfrac(N * N), wy(N * N);
		for (int z = 0; z < N; z++)
		for (int x = 0; x < N; x++) {
			float g = 0, nk = 0, nw = 0, wmax = -1e9f;
			for (int s = 0; s < 4; s++) {
				size_t si = (size_t)(z * 2 + s / 2) * S + (x * 2 + s % 2);
				if (!std::isnan(m_ground[si])) {
					g += m_ground[si];
					nk++;
				}
				if (!std::isnan(m_water[si])) {
					nw++;
					wmax = std::max(wmax, m_water[si]);
				}
			}
			size_t i = z * N + x;
			known[i] = nk > 0 ? 1.0f : 0.0f;
			ground[i] = nk > 0 ? g / nk : 0.0f;
			wfrac[i] = nk > 0 ? nw / nk : 0.0f;
			wy[i] = nw > 0 ? wmax : 0.0f;
		}

		// smoothed ground (valleys, mountains); unknown cells take it over
		std::vector<float> smooth;
		std::vector<float> ksum;
		blur(ground, known, 10, smooth, &ksum);
		for (size_t i = 0; i < ground.size(); i++) {
			if (known[i] <= 0.0f)
				ground[i] = ksum[i] > 0.0f ? smooth[i] : y_max; // no fog there
			if (ksum[i] <= 0.0f)
				smooth[i] = y_max;
		}

		// water: widen narrow rivers (max over 2 cells), then soften
		std::vector<float> wdil(N * N), wlevel_w(N * N);
		for (int z = 0; z < N; z++)
		for (int x = 0; x < N; x++) {
			float m = 0, lv = 0;
			for (int dz = -2; dz <= 2; dz++)
			for (int dx = -2; dx <= 2; dx++) {
				int xx = core::clamp(x + dx, 0, N - 1), zz = core::clamp(z + dz, 0, N - 1);
				float f = wfrac[zz * N + xx];
				if (f > m) {
					m = f;
					lv = wy[zz * N + xx];
				}
			}
			wdil[z * N + x] = m;
			wlevel_w[z * N + x] = lv;
		}
		std::vector<float> ones(N * N, 1.0f), river, wlevel, wide;
		blur(wdil, ones, 2, river);
		blur(wlevel_w, wdil, 4, wlevel);
		// open water (lakes, the sea) only gets thinner wisps; rivers and
		// ponds in the land, which cool down at night, the thick mist
		blur(wfrac, ones, 8, wide);
		for (size_t i = 0; i < river.size(); i++) {
			float t = core::clamp((wide[i] - 0.5f) / 0.4f, 0.0f, 1.0f);
			river[i] *= 1.0f - 0.55f * t * t * (3.0f - 2.0f * t);
		}

		const float base = m_scan_base;
		auto q = [&](float y) {
			return (u32)core::clamp((int)std::lround((y - base) / 2.0f), 0, 255);
		};
		floor_y = 1e9f;
		ceil_y = -1e9f;
		max_ground = -1e9f;
		std::vector<u32> px(N * N);
		for (size_t i = 0; i < px.size(); i++) {
			float r = core::clamp(river[i] * 1.6f, 0.0f, 1.0f);
			float wl = r > 0.0f ? wlevel[i] : ground[i];
			if (r <= 0.01f)
				wl = ground[i];
			px[i] = (q(smooth[i]) << 24) | (q(ground[i]) << 16) |
				((u32)std::lround(r * 255.0f) << 8) | q(wl);
			if (ground[i] >= y_max)
				continue;
			max_ground = std::max(max_ground, std::max(smooth[i], ground[i]));
			// fog slab (matches the shader's fog tops, at the thickest)
			float valley = smooth[i] - ground[i];
			bool has = false;
			if (r > 0.01f) {
				ceil_y = std::max(ceil_y, wl + 7.0f + 0.3f * core::clamp(smooth[i] - wl, 0.0f, 30.0f) + 4.0f);
				has = true;
			}
			if (valley > 1.0f) {
				ceil_y = std::max(ceil_y, ground[i] + valley * 0.45f + 6.0f);
				has = true;
			}
			if (has)
				floor_y = std::min(floor_y, std::min(ground[i], wl) - 1.0f);
		}

		if (!texture) {
			bool mip = driver->getTextureCreationFlag(video::ETCF_CREATE_MIP_MAPS);
			driver->setTextureCreationFlag(video::ETCF_CREATE_MIP_MAPS, false);
			video::IImage *img = driver->createImage(video::ECF_A8R8G8B8, core::dimension2du(N, N));
			memcpy(img->getData(), px.data(), px.size() * sizeof(u32));
			texture = driver->addTexture("__ground_fog_field", img);
			img->drop();
			driver->setTextureCreationFlag(video::ETCF_CREATE_MIP_MAPS, mip);
		} else if (void *dst = texture->lock(video::ETLM_WRITE_ONLY)) {
			memcpy(dst, px.data(), px.size() * sizeof(u32));
			texture->unlock();
		}
		valid = texture != nullptr;
		origin = m_scan_origin;
		base_y = base;
	}
};

/*
	Resources: noise textures, lifetime of the pipeline
*/
class CloudResources : public RenderPipelineObject
{
public:
	video::ITexture *noise = nullptr;
	video::ITexture *weather = nullptr;
	video::IVideoDriver *driver = nullptr;
	GroundFogField fog;

	CloudResources()
	{
		getVolumetricCloudState().pipeline_active = true;
	}

	~CloudResources()
	{
		getVolumetricCloudState().pipeline_active = false;
		if (driver) {
			if (noise)
				driver->removeTexture(noise);
			if (weather)
				driver->removeTexture(weather);
			fog.destroy(driver);
		}
	}

	void reset(PipelineContext &context) override
	{
		if (noise)
			return;
		driver = context.device->getVideoDriver();
		const CloudNoiseData &data = getCloudNoise();

		bool mip = driver->getTextureCreationFlag(video::ETCF_CREATE_MIP_MAPS);
		driver->setTextureCreationFlag(video::ETCF_CREATE_MIP_MAPS, false);

		auto make = [&](const char *name, const std::vector<u32> &px, u32 size) {
			video::IImage *img = driver->createImage(video::ECF_A8R8G8B8,
					core::dimension2du(size, size));
			memcpy(img->getData(), px.data(), px.size() * sizeof(u32));
			video::ITexture *tex = driver->addTexture(name, img);
			img->drop();
			return tex;
		};
		noise = make("__volumetric_cloud_noise", data.atlas, ATLAS);
		weather = make("__volumetric_cloud_weather", data.weather, WEATHER_N);

		driver->setTextureCreationFlag(video::ETCF_CREATE_MIP_MAPS, mip);
	}
};

/*
	Computes the per-frame uniforms and decides whether the passes run
*/
class CloudPrepareStep : public TrivialRenderStep
{
	TextureBuffer *m_buffer;
	CloudResources *m_res;
	u8 m_lowres_index;
	float m_fog_strength;
	bool m_underwater_enabled;
	float m_fog_amount = 0.0f;
	float m_fog_mountain = 0.0f;
	u64 m_last_ms = 0;
	core::matrix4 m_prev_vp;
	double m_prev_cam[3] {};
	bool m_prev_valid = false;
	float m_frame = 0;
	float m_shadow_strength;
	float m_variation;
	float m_storms;
	u64 m_start_ms;

public:
	CloudPrepareStep(TextureBuffer *buffer, CloudResources *res, u8 lowres_index) :
		m_buffer(buffer), m_res(res), m_lowres_index(lowres_index)
	{
		m_fog_strength = core::clamp(g_settings->getFloat("ground_fog"), 0.0f, 2.0f);
		m_underwater_enabled = g_settings->getBool("enable_underwater_effects");
		m_shadow_strength = g_settings->getBool("volumetric_cloud_shadows") ? 1.0f : 0.0f;
		m_variation = core::clamp(g_settings->getFloat("volumetric_clouds_variation"), 0.0f, 1.0f);
		m_storms = core::clamp(g_settings->getFloat("volumetric_clouds_towers"), 0.0f, 1.0f);
		m_start_ms = porting::getTimeMs();
	}

	void run(PipelineContext &context) override
	{
		const VolumetricCloudState &s = getVolumetricCloudState();
		CloudFrameUniforms &f = g_frame;
		// (the camera, light and sky values below are also used by the
		// ground fog and the underwater passes, so they are always set)
		f.run = s.style_volumetric && s.visible && s.density > 0.0f;

		Camera *camera = context.client->getCamera();
		scene::ICameraSceneNode *node = camera->getCameraNode();

		// Rotation-only view, so everything is relative to the camera
		core::matrix4 view = node->getViewMatrix();
		view.setTranslation(v3f(0, 0, 0));
		core::matrix4 vp = node->getProjectionMatrix();
		vp *= view;
		vp.getInverse(f.inv_view_proj);

		// Camera in cloud space: world position minus wind offset, wrapped
		v3f cam_rel = node->getAbsolutePosition();
		v3s16 offset = camera->getOffset();
		double cam[3] = {
			(cam_rel.X + offset.X * BS - s.origin.X) / BS,
			(cam_rel.Y + offset.Y * BS) / BS,
			(cam_rel.Z + offset.Z * BS - s.origin.Y) / BS,
		};
		auto wrap = [](double v) {
			return (float)(v - std::floor(v / WEATHER_PERIOD) * WEATHER_PERIOD);
		};
		f.camera = v3f(wrap(cam[0]), (float)cam[1], wrap(cam[2]));

		v3f delta((cam[0] - m_prev_cam[0]) * BS, (cam[1] - m_prev_cam[1]) * BS,
				(cam[2] - m_prev_cam[2]) * BS);
		bool history_ok = f.run && m_prev_valid && delta.getLength() < 30.0f * BS;
		f.camera_delta = delta;
		f.prev_view_proj = history_ok ? m_prev_vp : vp;
		m_prev_vp = vp;
		std::copy(cam, cam + 3, m_prev_cam);
		m_prev_valid = f.run;

		// Cloud layer. Server thickness is scaled up: the classic clouds are
		// 16 nodes thick by default, real cumulus are far taller than wide
		// voxel slabs suggest.
		float bottom = s.height;
		float thickness = std::max(s.thickness, 2.0f) * 8.0f;
		f.layer[0] = bottom;
		f.layer[1] = bottom + thickness;
		f.layer[2] = std::min(s.density, 1.0f);
		m_frame = std::fmod(m_frame + 1.0f, 1024.0f);
		f.layer[3] = m_frame;

		// Light source: sun, or moon at night
		v3f sun = s.sun_dir, moon = s.moon_dir;
		const v3f tint(s.color_bright.r, s.color_bright.g, s.color_bright.b);
		auto elev_fade = [](float y, float lo, float hi) {
			float t = core::clamp((y - lo) / (hi - lo), 0.0f, 1.0f);
			return t * t * (3.0f - 2.0f * t);
		};
		// Rayleigh-ish transmittance through the atmosphere, relative to noon
		auto atmosphere = [](float y) {
			const v3f beta(0.050f, 0.131f, 0.293f);
			float m = 1.0f / (std::max(y, 0.0f) + 0.035f);
			v3f t(std::exp(-beta.X * (m - 1.0f)), std::exp(-beta.Y * (m - 1.0f)),
					std::exp(-beta.Z * (m - 1.0f)));
			return t;
		};
		// (sun_visible only hides the sun disc, the sun still lights the world)
		float sun_vis = elev_fade(sun.Y, -0.06f, 0.10f);
		float moon_vis = elev_fade(moon.Y, -0.06f, 0.15f);
		const bool lit_by_sun = sun.Y > -0.03f || moon_vis <= 0.0f;
		if (lit_by_sun) {
			f.light_dir = sun;
			v3f c = atmosphere(sun.Y) * sun_vis * 1.25f;
			f.light_color = v3f(c.X * tint.X, c.Y * tint.Y, c.Z * tint.Z);
		} else {
			f.light_dir = moon;
			float k = moon_vis * (s.moon_visible ? 0.07f : 0.022f);
			f.light_color = v3f(0.70f * k * tint.X, 0.78f * k * tint.Y, 0.95f * k * tint.Z);
		}
		f.light_dir.normalize();
		if (f.light_dir.Y < 0.02f) {
			// keep the light marching sensible when the body is at the horizon
			f.light_dir.Y = 0.02f;
			f.light_dir.normalize();
		}

		auto to3 = [](const video::SColorf &c) { return v3f(c.r, c.g, c.b); };
		v3f sky = to3(s.sky_color), hor = to3(s.horizon_color);
		v3f shadow = to3(s.color_shadow);
		v3f amb_floor = to3(s.color_ambient);
		f.ambient_top = sky * 0.75f + hor * 0.2f;
		f.ambient_top = v3f(f.ambient_top.X * tint.X, f.ambient_top.Y * tint.Y, f.ambient_top.Z * tint.Z);
		v3f bottom_c = hor * 0.4f;
		f.ambient_bottom = v3f(bottom_c.X * shadow.X, bottom_c.Y * shadow.Y, bottom_c.Z * shadow.Z);
		f.ambient_top = v3f(std::max(f.ambient_top.X, amb_floor.X),
				std::max(f.ambient_top.Y, amb_floor.Y), std::max(f.ambient_top.Z, amb_floor.Z));
		f.ambient_bottom = v3f(std::max(f.ambient_bottom.X, amb_floor.X * 0.7f),
				std::max(f.ambient_bottom.Y, amb_floor.Y * 0.7f),
				std::max(f.ambient_bottom.Z, amb_floor.Z * 0.7f));
		f.horizon = hor;

		// Moonlit night: keep the ambient light cool blue (never grey-brown),
		// consistent with the moonlit night sky
		float night = 1.0f - elev_fade(sun.Y, -0.12f, 0.02f);
		if (night > 0.0f) {
			auto cool = [&](v3f c, float floor_lum) {
				float lum = std::max(c.X * 0.3f + c.Y * 0.59f + c.Z * 0.11f, floor_lum);
				v3f tinted(lum * 0.88f, lum * 0.95f, lum * 1.12f);
				return c + (tinted - c) * night;
			};
			float moon_lift = s.moon_visible ? moon_vis : 0.0f;
			f.ambient_top = cool(f.ambient_top, 0.035f * moon_lift);
			f.ambient_bottom = cool(f.ambient_bottom, 0.018f * moon_lift);
		}

		// Default color_bright alpha is 229 (0.9); treat that as fully opaque
		f.misc[0] = core::clamp(s.color_bright.a / 0.9f, 0.0f, 1.0f);
		f.misc[1] = history_ok ? 0.12f : 1.0f;
		// (not `light_dir == sun`: light_dir is normalized, so an exact
		// comparison failed on random frames and the shadows flickered)
		f.misc[2] = m_shadow_strength * sun_vis * (lit_by_sun ? 1.0f : 0.0f);
		f.misc[3] = sun_vis;

		// Weather variation: the large scale coverage map drifts with the
		// cloud field; on top of that it evolves (7 min cycle), fast enough
		// to watch regions cloud over and clear up.
		double secs = (porting::getTimeMs() - m_start_ms) / 1000.0;
		v2f wind = s.speed;
		float wind_len = wind.getLength();
		v2f wdir = wind_len > 1e-3f ? wind / wind_len : v2f(1.0f, 0.0f);
		f.variation[0] = m_variation;
		f.variation[1] = (float)std::fmod(secs * (2.0 * M_PI / 420.0), 2.0 * M_PI);
		f.variation[2] = wdir.X;
		f.variation[3] = wdir.Y;
		// Detail noise churns slowly downwind (scaled by height in the shader:
		// tops drift a bit faster); in units of the 64 node detail period.
		double churn = secs * (std::max(wind_len, 0.5f) * 0.25 + 0.15) / 64.0;
		f.scroll[0] = (float)std::fmod(churn * wdir.X, 1024.0);
		f.scroll[1] = (float)std::fmod(churn * wdir.Y, 1024.0);
		// High cirrus moves faster than the cumulus below (cirrus space is
		// already attached to the cloud field), in cirrus noise uv
		double cirrus = secs * (std::max(wind_len, 0.5f) * 1.5) / 2048.0;
		f.scroll[2] = (float)std::fmod(cirrus * wdir.X, 1.0);
		f.scroll[3] = (float)std::fmod(cirrus * wdir.Y * 4.0, 1.0);

		// Giant cumulus: towers rising far above the layer. They need some
		// cloud to grow from; each one rises over a few minutes and dissolves
		// again (about 12 minute cycles, timed in the shader). The biggest
		// tops reach about 1100 nodes above the cloud base.
		float layer_thickness = std::max(f.layer[1] - f.layer[0], 1.0f);
		float storm_gate = core::clamp((s.density - 0.08f) / 0.25f, 0.0f, 1.0f);
		f.storm[0] = m_storms * storm_gate;
		f.storm[1] = std::max(1100.0f / layer_thickness, 4.0f);
		f.storm[2] = (float)std::fmod(secs, 131072.0);
		f.storm[3] = 0.0f;
		// The cloud shapes boil: their noise rises slowly through the layer
		// (about 0.5 nodes/s), so clouds form, grow and fade while you watch;
		// tower lumps rise faster (about 2.5 nodes/s), like real updrafts.
		f.evolve[0] = (float)std::fmod(secs * 0.5 / 256.0, 1.0);
		f.evolve[1] = (float)std::fmod(secs * 2.5 / 512.0, 1.0);

		// Weather from the server's weather mod (set_lighting): rain
		// curtains under the clouds, lightning lighting them up
		{
			const auto &w = context.client->getEnv().getLocalPlayer()->getLighting().weather;
			f.weather[0] = w.rain;
			f.weather[1] = w.lightning;
		}

		const v3f cam_world = cam_rel / BS + intToFloat(offset, 1.0f);
		const u64 now = porting::getTimeMs();
		float dtime = m_last_ms ? std::min((now - m_last_ms) / 1000.0f, 0.5f) : 0.0f;
		m_last_ms = now;

		// Under water: the water medium replaces fog and clouds
		float uw[4];
		f.underwater = m_underwater_enabled && getUnderwaterColor(context.client, uw);
		if (f.underwater) {
			std::copy(uw, uw + 4, f.uw_color);
			// sunlight bent down by the surface (Snell, n = 1.33)
			v3f L = f.light_dir;
			v2f h(L.X / 1.33f, L.Z / 1.33f);
			float hy = std::sqrt(std::max(1.0f - h.getLengthSQ(), 0.0f));
			f.uw_light[0] = h.X;
			f.uw_light[1] = hy;
			f.uw_light[2] = h.Y;
			// how much direct sunlight (or moonlight) reaches the water here:
			// day light at the camera is reduced by depth and by anything
			// overhead
			auto &map = context.client->getEnv().getClientMap();
			MapNode n = map.getNode(floatToInt(cam_world * BS, BS));
			float day = n.getLight(LIGHTBANK_DAY, context.client->ndef()->getLightingFlags(n)) / 15.0f;
			float exposure = core::clamp((day - 0.25f) / 0.6f, 0.0f, 1.0f);
			float body = lit_by_sun ? sun_vis : moon_vis * 0.12f;
			f.uw_light[3] = body * exposure;
			f.uw_camera[0] = std::fmod(cam_world.X, 64.0f);
			f.uw_camera[1] = cam_world.Y;
			f.uw_camera[2] = std::fmod(cam_world.Z, 64.0f);
			f.uw_camera[3] = (float)std::fmod(secs, 4096.0);
		}

		// Ground fog: mist settling over water and in valleys around dawn,
		// cloud clinging to the mountains a little longer
		f.fog = false;
		if (m_fog_strength > 0.0f && m_res->driver) {
			auto &field = m_res->fog;
			field.update(context.client, m_res->driver, cam_world);

			auto ss = [](float a, float b, float x) {
				float t = core::clamp((x - a) / (b - a), 0.0f, 1.0f);
				return t * t * (3.0f - 2.0f * t);
			};
			// builds up during the night, thickest around sunrise
			// (time 0.25 = 6:00), burns off during the morning
			auto daily = [&](float tod, float burn_start, float burn_end) {
				if (tod < 0.2f)
					return 0.55f + 0.45f * ss(0.0f, 0.2f, tod);
				if (tod < burn_start)
					return 1.0f;
				if (tod < burn_end)
					return 1.0f - ss(burn_start, burn_end, tod);
				return 0.55f * ss(0.76f, 1.0f, tod);
			};
			ClientEnvironment &env = context.client->getEnv();
			const auto &w = env.getLocalPlayer()->getLighting().weather;
			float tod = env.getTimeOfDayF();
			// climate: humid and mild air fogs up, dry or hot air hardly
			float humid = ss(20.0f, 80.0f, w.humidity);
			float mild = (1.0f - ss(60.0f, 92.0f, w.heat)) * (0.5f + 0.5f * ss(-15.0f, 15.0f, w.heat));
			float climate = std::max(humid * mild, std::max(w.wetness * 0.7f, w.rain * 0.5f));
			// not every morning is as foggy
			u32 day = env.getDayCount() + (tod > 0.5f ? 1 : 0);
			float luck = 0.55f + 0.45f * hashf(hash_u32(day * 2654435761U + 17));
			float target = m_fog_strength * climate * luck * daily(tod, 0.27f, 0.42f);
			// mountains keep their cloud longer, and get it in rain all day
			float target_m = m_fog_strength * std::max(climate * luck * daily(tod, 0.30f, 0.52f),
					w.rain * 0.7f) * (0.4f + 0.6f * humid);
			// ease changes (biome borders, weather)
			float k = 1.0f - std::exp(-dtime * 0.4f);
			if (!field.valid)
				k = 0.0f;
			m_fog_amount += (target - m_fog_amount) * k;
			m_fog_mountain += (target_m - m_fog_mountain) * k;

			// low cloud band: higher in drier air
			float m_base = 42.0f + 30.0f * (1.0f - humid);
			float m_top = m_base + 26.0f + 14.0f * humid;

			float floor_y = field.floor_y, ceil_y = field.ceil_y;
			bool valley = m_fog_amount > 0.004f && ceil_y > floor_y;
			bool mountain = m_fog_mountain > 0.004f && field.max_ground > m_base - 30.0f;
			if (mountain) {
				floor_y = std::min(floor_y, m_base - 2.0f);
				ceil_y = std::max(ceil_y, m_top + 4.0f);
			}
			f.fog = field.valid && !f.underwater && (valley || mountain);
			f.fog_params[0] = valley ? m_fog_amount : 0.0f;
			f.fog_params[1] = mountain ? m_fog_mountain : 0.0f;
			f.fog_params[2] = m_base;
			f.fog_params[3] = m_top;
			f.fog_field[0] = field.base_y;
			f.fog_field[1] = (float)GroundFogField::SIZE;
			f.fog_field[2] = floor_y;
			f.fog_field[3] = ceil_y;
			f.fog_camera[0] = cam_world.X - field.origin.X;
			f.fog_camera[1] = cam_world.Z - field.origin.Y;
			f.fog_camera[2] = cam_world.Y;
			f.fog_camera[3] = (float)std::fmod(secs, 4096.0);
			if (!f.fog)
				f.fog_params[0] = f.fog_params[1] = 0.0f;
		}


		video::ITexture *lowres = m_buffer->getTexture(m_lowres_index);
		if (lowres) {
			auto sz = lowres->getSize();
			f.lowres_texel[0] = 1.0f / std::max(1U, sz.Width);
			f.lowres_texel[1] = 1.0f / std::max(1U, sz.Height);
		}
	}
};

/*
	A fullscreen pass with inputs from the pipeline buffer and the noise
	textures.
*/
class CloudPass : public RenderStep
{
public:
	// texture sources
	static constexpr int SRC_NOISE = -1;
	static constexpr int SRC_WEATHER = -2;
	static constexpr int SRC_FOG = -3;

	enum Mode {
		CLOUDS,         // cloud march / history: only while there are clouds
		COMPOSITE,      // clouds onto the scene
		FOG,            // ground fog onto the scene (blended like COMPOSITE)
		WATER_ABSORB,   // under water: scene *= transmittance
		WATER_SCATTER,  // under water: scene += in-scattered light
	};

	CloudPass(u32 shader_id, const std::vector<int> &inputs, CloudResources *res,
			Mode mode) :
		m_shader_id(shader_id), m_inputs(inputs), m_res(res), m_mode(mode)
	{
		assert(inputs.size() <= video::MATERIAL_MAX_TEXTURES);
		const bool composite = mode == COMPOSITE || mode == FOG;
		m_material.UseMipMaps = false;
		m_material.ZBuffer = video::ECFN_DISABLED;
		m_material.ZWriteEnable = video::EZW_OFF;
		m_material.BackfaceCulling = false;
		for (u32 k = 0; k < m_inputs.size(); ++k) {
			auto &l = m_material.TextureLayers[k];
			l.AnisotropicFilter = 0;
			l.MinFilter = video::ETMINF_NEAREST_MIPMAP_NEAREST;
			l.MagFilter = video::ETMAGF_NEAREST;
			l.TextureWrapU = video::ETC_CLAMP_TO_EDGE;
			l.TextureWrapV = video::ETC_CLAMP_TO_EDGE;
		}
		if (composite) {
			// dst = cloud_light + dst * transmittance, keep destination alpha
			m_material.BlendOperation = video::EBO_ADD;
			m_material.BlendFactor = video::pack_textureBlendFuncSeparate(
					video::EBF_ONE, video::EBF_SRC_ALPHA,
					video::EBF_ZERO, video::EBF_ONE);
		} else if (mode == WATER_ABSORB) {
			// dst = dst * src (per channel), keep destination alpha
			m_material.BlendOperation = video::EBO_ADD;
			m_material.BlendFactor = video::pack_textureBlendFuncSeparate(
					video::EBF_ZERO, video::EBF_SRC_COLOR,
					video::EBF_ZERO, video::EBF_ONE);
		} else if (mode == WATER_SCATTER) {
			// dst = dst + src
			m_material.BlendOperation = video::EBO_ADD;
			m_material.BlendFactor = video::pack_textureBlendFuncSeparate(
					video::EBF_ONE, video::EBF_ONE,
					video::EBF_ZERO, video::EBF_ONE);
		}
	}

	void setFilter(u8 index, bool bilinear, bool repeat)
	{
		auto &l = m_material.TextureLayers[index];
		l.MinFilter = bilinear ? video::ETMINF_LINEAR_MIPMAP_NEAREST : video::ETMINF_NEAREST_MIPMAP_NEAREST;
		l.MagFilter = bilinear ? video::ETMAGF_LINEAR : video::ETMAGF_NEAREST;
		l.TextureWrapU = l.TextureWrapV = repeat ? video::ETC_REPEAT : video::ETC_CLAMP_TO_EDGE;
	}

	void setRenderSource(RenderSource *source) override { m_source = source; }
	void setRenderTarget(RenderTarget *target) override { m_target = target; }

	void run(PipelineContext &context) override
	{
		bool active;
		switch (m_mode) {
		case CLOUDS: active = g_frame.run; break;
		case COMPOSITE: active = g_frame.run; break;
		case FOG: active = g_frame.fog; break;
		default: active = g_frame.underwater; break;
		}
		if (!active)
			return;
		if (m_target)
			m_target->activate(context);

		m_material.MaterialType = context.client->getShaderSource()->getShaderInfo(m_shader_id).material;
		for (u32 i = 0; i < m_inputs.size(); i++) {
			int in = m_inputs[i];
			video::ITexture *tex = nullptr;
			if (in == SRC_NOISE)
				tex = m_res->noise;
			else if (in == SRC_WEATHER)
				tex = m_res->weather;
			else if (in == SRC_FOG)
				tex = m_res->fog.texture ? m_res->fog.texture : m_res->weather;
			else
				tex = m_source->getTexture((u8)in);
			m_material.TextureLayers[i].Texture = tex;
		}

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
	std::vector<int> m_inputs;
	CloudResources *m_res;
	Mode m_mode;
	RenderSource *m_source = nullptr;
	RenderTarget *m_target = nullptr;
	video::SMaterial m_material;
};

/*
	Render target that never clears (to draw on top of the scene)
*/
class LoadTextureBufferOutput : public TextureBufferOutput
{
public:
	using TextureBufferOutput::TextureBufferOutput;
	void reset(PipelineContext &context) override
	{
		TextureBufferOutput::reset(context);
		m_clear = false;
	}
};

/*
	Swap the history textures, only if the passes ran
*/
class CloudSwapStep : public TrivialRenderStep
{
	TextureBuffer *m_buffer;
	u8 m_a, m_b;
public:
	CloudSwapStep(TextureBuffer *buffer, u8 a, u8 b) : m_buffer(buffer), m_a(a), m_b(b) {}
	void run(PipelineContext &context) override
	{
		if (g_frame.run)
			m_buffer->swapTextures(m_a, m_b);
	}
};

u32 getCloudShader(IWritableShaderSource *ssrc, const std::string &name,
		const ShaderConstants &consts,
		video::E_MATERIAL_TYPE base_mat = video::EMT_SOLID,
		const std::string &source = "")
{
	// One setter instance per shader, kept alive for the process lifetime
	// (shader ids are cached by setter pointer, so it must stay stable).
	static std::map<std::string, irr_ptr<CloudUniformSetter>> setters;
	auto &setter = setters[name];
	if (!setter)
		setter.reset(new CloudUniformSetter());
	return ssrc->getShader(source.empty() ? name : source, consts, base_mat, setter.get());
}

} // namespace

u32 getCloudOccludedShader(Client *client, const std::string &name)
{
	ShaderConstants consts;
	consts["CLOUD_OCCLUSION"] = 1;
	return getCloudShader(client->getShaderSource(), name, consts,
			video::EMT_TRANSPARENT_ALPHA_CHANNEL_REF);
}

void addVolumetricClouds(RenderPipeline *pipeline, TextureBuffer *buffer,
		v2f scale, Client *client, u8 color_index, u8 depth_index, u8 free_index)
{
	auto driver = client->getSceneManager()->getVideoDriver();
	auto *ssrc = client->getShaderSource();

	const std::string quality = g_settings->get("volumetric_clouds_quality");
	float res_scale;
	int steps, light_steps;
	if (quality == "low") {
		res_scale = 0.25f;
		steps = 20;
		light_steps = 3;
	} else if (quality == "high") {
		res_scale = 0.5f;
		steps = 56;
		light_steps = 6;
	} else {
		res_scale = 0.5f;
		steps = 32;
		light_steps = 4;
	}
	const bool shadows = g_settings->getBool("volumetric_cloud_shadows");

	const bool float_ok = driver->queryFeature(video::EVDF_RENDER_TO_FLOAT_TEXTURE) &&
		driver->queryTextureFormat(video::ECF_A16B16G16R16F);
	const auto format = float_ok ? video::ECF_A16B16G16R16F : video::ECF_A8R8G8B8;

	const u8 TEX_RAW = free_index;
	const u8 TEX_HIST = free_index + 1;      // current history (written)
	const u8 TEX_HIST_PREV = free_index + 2; // previous history (read)
	v2f lowres = scale * res_scale;
	buffer->setTexture(TEX_RAW, lowres, "clouds_raw", format);
	buffer->setTexture(TEX_HIST, lowres, "clouds_history_a", format);
	buffer->setTexture(TEX_HIST_PREV, lowres, "clouds_history_b", format);

	ShaderConstants consts;
	consts["CLOUD_STEPS"] = steps;
	consts["CLOUD_LIGHT_STEPS"] = light_steps;
	// the giant cumulus slab above the layer is marched more coarsely
	consts["STORM_STEPS"] = std::max(steps / 2, 8);
	consts["CLOUD_SHADOWS"] = shadows ? 1 : 0;

	verbosestream << "addVolumetricClouds(): quality=" << quality << " steps=" << steps
		<< " light_steps=" << light_steps << " res_scale=" << res_scale << std::endl;

	consts["GROUND_FOG_STEPS"] = quality == "low" ? 12 : (quality == "high" ? 28 : 20);
	// animated jitter only when TAA averages it out
	consts["GROUND_FOG_TAA"] = g_settings->getBool("enable_taa") ? 1 : 0;

	auto *res = pipeline->createOwned<CloudResources>();
	pipeline->addStep<CloudPrepareStep>(buffer, res, TEX_RAW);

	// 1. raymarch
	u32 id = getCloudShader(ssrc, "volumetric_clouds", consts);
	auto *march = pipeline->addStep<CloudPass>(id, std::vector<int>{
			depth_index, CloudPass::SRC_NOISE, CloudPass::SRC_WEATHER}, res, CloudPass::CLOUDS);
	march->setFilter(1, true, false);
	march->setFilter(2, true, true);
	march->setRenderSource(buffer);
	march->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, TEX_RAW));

	// 2. temporal accumulation
	id = getCloudShader(ssrc, "volumetric_clouds_temporal", consts);
	auto *temporal = pipeline->addStep<CloudPass>(id, std::vector<int>{
			TEX_RAW, TEX_HIST_PREV}, res, CloudPass::CLOUDS);
	temporal->setFilter(1, true, false);
	temporal->setRenderSource(buffer);
	temporal->setRenderTarget(pipeline->createOwned<TextureBufferOutput>(buffer, TEX_HIST));

	// 3. composite onto the scene
	id = getCloudShader(ssrc, "volumetric_clouds_composite", consts);
	auto *composite = pipeline->addStep<CloudPass>(id, std::vector<int>{
			TEX_HIST, depth_index, CloudPass::SRC_WEATHER, CloudPass::SRC_NOISE},
			res, CloudPass::COMPOSITE);
	composite->setFilter(0, true, false);
	composite->setFilter(2, true, true);
	composite->setFilter(3, true, false);
	composite->setRenderSource(buffer);
	auto *scene_out = pipeline->createOwned<LoadTextureBufferOutput>(buffer, color_index);
	composite->setRenderTarget(scene_out);

	// 4. ground fog, in front of the clouds
	// (separate pass: a material has at most 4 textures)
	id = getCloudShader(ssrc, "ground_fog", consts);
	auto *fog = pipeline->addStep<CloudPass>(id, std::vector<int>{
			depth_index, CloudPass::SRC_NOISE, CloudPass::SRC_FOG}, res, CloudPass::FOG);
	fog->setFilter(1, true, false);
	fog->setFilter(2, true, false);
	fog->setRenderSource(buffer);
	fog->setRenderTarget(scene_out);

	// 5. under water: the water between the camera and everything it sees
	// (objects and the sky included), in two blended passes
	if (g_settings->getBool("enable_underwater_effects")) {
		for (int pass = 0; pass < 2; pass++) {
			ShaderConstants uc;
			uc["UW_SCATTER"] = pass;
			id = getCloudShader(ssrc, pass ? "underwater_scatter" : "underwater_absorb",
					uc, video::EMT_SOLID, "underwater");
			auto *uw = pipeline->addStep<CloudPass>(id, std::vector<int>{
					depth_index, CloudPass::SRC_NOISE}, res,
					pass ? CloudPass::WATER_SCATTER : CloudPass::WATER_ABSORB);
			uw->setFilter(1, true, false);
			uw->setRenderSource(buffer);
			uw->setRenderTarget(scene_out);
		}
	}

	pipeline->addStep<CloudSwapStep>(buffer, TEX_HIST, TEX_HIST_PREV);
}

bool wantAtmospherePasses()
{
	return g_settings->get("cloud_style") == "volumetric" ||
		g_settings->getFloat("ground_fog") > 0.0f ||
		g_settings->getBool("enable_underwater_effects");
}

bool getUnderwaterColor(Client *client, float out[4])
{
	out[0] = out[1] = out[2] = out[3] = 0.0f;
	auto &map = client->getEnv().getClientMap();
	const NodeDefManager *ndef = client->ndef();
	v3f cam_pos = client->getCamera()->getPosition();
	v3s16 np = floatToInt(cam_pos, BS);
	const ContentFeatures &cf = ndef->get(map.getNode(np));
	if (!cf.isLiquidRender())
		return false;

	video::SColor pc = cf.post_effect_color;
	v3f c(pc.getRed(), pc.getGreen(), pc.getBlue());
	if (pc.getAlpha() == 0)
		c = v3f(30, 60, 90);
	video::SColor l = map.getCameraLightColor();
	// light reaching the camera (sky or lamps), not too dark so the near
	// water stays readable
	float light = std::max((0.2126f * l.getRed() + 0.7152f * l.getGreen() +
			0.0722f * l.getBlue()) / 255.f, 0.04f);
	c *= light / 255.f;
	// distance up to the water surface (nodes)
	int up = 0;
	while (up < 16 && ndef->get(map.getNode(np + v3s16(0, up + 1, 0))).isLiquidRender())
		up++;
	float surface = np.Y + up + 0.5f - cam_pos.Y / BS;
	out[0] = c.X;
	out[1] = c.Y;
	out[2] = c.Z;
	out[3] = 1.f + std::max(surface, 0.f);
	return true;
}
