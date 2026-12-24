// Volumetric clouds: raymarch pass (reduced resolution)

#if defined(GL_ES) && defined(GL_FRAGMENT_PRECISION_HIGH)
precision highp float;
#endif
//
// Output: rgb = in-scattered light (linear, premultiplied), a = transmittance

#define depthmap texture0
#define noiseAtlas texture1
#define weatherMap texture2

uniform sampler2D depthmap;
uniform sampler2D noiseAtlas;
uniform sampler2D weatherMap;

uniform mat4 cloudInvViewProj;
uniform vec3 cloudCamera;       // cloud space, nodes
uniform vec4 cloudLayer;        // bottom, top, coverage, frame
uniform vec3 cloudLightDir;
uniform vec3 cloudLightColor;   // linear
uniform vec3 cloudAmbientTop;   // gamma
uniform vec3 cloudAmbientBottom;// gamma
uniform vec3 cloudHorizon;      // gamma
uniform vec4 cloudMisc;         // opacity, history blend, shadow strength, sun visibility
uniform vec2 cloudLowResTexel;
uniform vec4 cloudVariation;    // variation amount, weather phase, wind dir xz
uniform vec4 cloudScroll;       // detail noise scroll, cirrus scroll
uniform vec4 cloudStorm;        // storm amount, storm top (layer thicknesses), time (s)
uniform vec4 cloudEvolve;       // layer boil, tower boil (noise uv)
uniform vec4 cloudWeather;      // rain, lightning flash

CENTROID_ VARYING_ mediump vec2 varTexCoord;

const float BS = 10.0;
const float WEATHER_PERIOD = 4096.0;
const float SHAPE_PERIOD = 256.0;
const float DETAIL_PERIOD = 64.0;
const float MAX_DIST = 6000.0;
// giant cumulus towers are seen from much further away
const float STORM_MAX_DIST = 12000.0;
const float EXTINCTION = 0.2; // per node at density 1

float remap(float v, float a, float b, float c, float d)
{
	return c + (v - a) / (b - a) * (d - c);
}

// 64^3 tileable noise stored as an 8x8 atlas of padded 66x66 slices
vec4 noise3(vec3 p)
{
	p = fract(p);
	float z = p.z * 64.0 - 0.5;
	float zi = floor(z);
	float f = z - zi;
	float s0 = mod(zi + 64.0, 64.0);
	float s1 = mod(zi + 65.0, 64.0);
	vec2 inner = p.xy * 64.0 + 1.0;
	vec2 t0 = vec2(mod(s0, 8.0), floor(s0 / 8.0)) * 66.0;
	vec2 t1 = vec2(mod(s1, 8.0), floor(s1 / 8.0)) * 66.0;
	return mix(texture2D(noiseAtlas, (t0 + inner) / 528.0),
		texture2D(noiseAtlas, (t1 + inner) / 528.0), f);
}

// Local weather from the weather map texel:
//   x = local coverage, y = towering cumulus, z = stratocumulus sheet,
//   w = fair-weather puffs.
// The server density is the mean; the large-scale regime (weather map alpha,
// slowly evolving) pushes it towards clear sky or overcast.
vec4 localWeather(vec4 w)
{
	float d = cloudLayer.z;
	float regime = w.a + 0.2 * sin(cloudVariation.y + w.g * 6.2832) +
		0.08 * sin(cloudVariation.y * 3.0 + w.b * 6.2832);
	float k = cloudVariation.x * min(4.4 * d * (1.0 - d), 1.1);
	float dl = clamp(d + (regime - 0.45) * k, 0.0, 1.0);
	float sheet = smoothstep(0.55, 0.9, dl);
	float tower = smoothstep(0.5, 0.8, w.g) * smoothstep(0.25, 0.5, dl) * (1.0 - sheet);
	float puff = (1.0 - smoothstep(0.15, 0.5, dl)) * (1.0 - tower);
	// fair weather: scattered small puffs stay, unless the sky is fully clear
	dl = max(dl, 0.24 * puff * smoothstep(0.05, 0.25, regime) * step(0.02, d));
	return vec4(dl, tower, sheet, puff);
}

float coverageAt(vec4 w, float dl)
{
	float cov = smoothstep(1.0 - dl - 0.12, 1.0 - dl + 0.18, w.r);
	return max(cov, smoothstep(0.75, 1.0, dl));
}

#define STORM_DETAIL
// Giant cumulus (cumulus congestus): clusters of cauliflower towers that
// rise out of the cloud layer, grow for a few minutes, then dissolve. Each
// 1024 node cell runs through life cycles of about 12 minutes; every cycle
// rolls a new tower, so a cell with a small cumulus now may hold a giant
// one later. A tower is a main column plus a few turrets that sprout at
// different times and heights; all of them lean with the wind shear and
// a little in their own direction, and their lumps boil upwards.
// h is in layer thicknesses (can exceed 1).
// cloudStorm: x = amount, y = highest top (layer thicknesses), z = time (s)
// cloudEvolve: x = layer boil, y = tower boil (noise uv, wraps at 1)
const float STORM_CELL = 1024.0;
const float STORM_CYCLE = 720.0;

vec4 stormHash(vec2 c)
{
	return fract(sin(vec4(dot(c, vec2(127.1, 311.7)), dot(c, vec2(269.5, 183.3)),
		dot(c, vec2(419.2, 371.9)), dot(c, vec2(91.7, 233.1)))) * 43758.5453);
}

float stormDensity(vec3 p, float h, bool detail)
{
	if (cloudStorm.x <= 0.0 || h < 0.0 || h > cloudStorm.y * 1.05)
		return 0.0;
	float thick = cloudLayer.y - cloudLayer.x;
	float hn = h * thick;
	// wind shear: tops lean downwind, increasingly with height
	vec2 q = p.xz - cloudVariation.zw * (hn * (0.12 + hn * 0.00012));
	vec2 cell = floor(q / STORM_CELL);
	// (cell indices wrap with the weather map, like the camera)
	vec2 cid = mod(cell, WEATHER_PERIOD / STORM_CELL);
	vec4 r0 = stormHash(cid);
	// this cell's life cycle (length and timing vary from cell to cell)
	float tc = cloudStorm.z / (STORM_CYCLE * mix(0.7, 1.3, r0.x)) + r0.y;
	float k = floor(tc);
	float phase = tc - k;
	vec4 r = stormHash(cid * 1.37 + vec2(k * 7.31 + 3.1, k * 3.17 + 11.7));
	if (r.x > cloudStorm.x * 0.6)
		return 0.0;
	// quiet, rise, mature, dissolve
	float rise = smoothstep(0.06, 0.5, phase);
	float fade = smoothstep(0.68, 1.0, phase);
	if (rise <= 0.0 || fade >= 1.0)
		return 0.0;
	vec2 centre = (cell + 0.5 + (r.zw - 0.5) * 0.16) * STORM_CELL;
	// only in cloudy weather; the wetter the region, the more vigorous
	vec4 wc = texture2D(weatherMap, centre / WEATHER_PERIOD);
	vec4 lw = localWeather(wc);
	float moist = smoothstep(0.2, 0.45, lw.x) * (1.0 - 0.6 * lw.z);
	if (moist <= 0.0)
		return 0.0;
	// mostly modest towers, now and then a giant one
	float size = r.y * r.y * mix(0.5, 1.0, moist) * mix(0.75, 1.0, wc.g);
	float topMax = mix(1.6, cloudStorm.y, size) * thick;
	float R = mix(150.0, 330.0, sqrt(size)) * mix(0.8, 1.0, r.z);
	float dist0 = length(q - centre);
	if (dist0 > R * 1.45 || hn > topMax)
		return 0.0;

	// lumps boil upwards through the tower
	vec4 n = noise3(vec3(q.x, q.y, hn) / (SHAPE_PERIOD * 2.0) - vec3(0.0, 0.0, cloudEvolve.y));
	float fbm = n.g * 0.625 + n.b * 0.25 + n.a * 0.125;
	float lump = n.r * 0.6 + fbm * 0.4;

	// main column, three turrets and a skirt rooted in the layer:
	// the closest (in units of their radius) shapes the tower
	float d = 1e3;
	for (int i = 0; i < 5; i++) {
		vec4 b = i == 0 ? vec4(0.5, 0.5, 1.0, 0.0) : stormHash(r.xy * 17.0 + float(i) * 5.3);
		float fi = float(i);
		vec2 off = (b.xy - 0.5) * R * (i == 0 ? 0.0 : 0.9);
		float bR = R * (i == 0 ? 1.0 : mix(0.4, 0.7, b.z));
		float bTop = topMax * (i == 0 ? 1.0 : mix(0.3, 0.85, b.w));
		// turrets start growing at different times
		float t0 = i == 0 ? 0.06 : mix(0.06, 0.4, b.z);
		float g = smoothstep(t0, t0 + 0.35, phase);
		if (i == 4) {
			// skirt: a broad bulge of the layer around the foot
			off = vec2(0.0);
			bR = R * 1.35;
			bTop = thick * 1.15;
			g = 1.0;
		}
		bTop *= mix(0.2, 1.0, g) * rise;
		float hs = hn / max(bTop, 1.0);
		if (hs >= 1.0 || g <= 0.0)
			continue;
		// each part leans a bit its own way, more towards the top
		vec2 lean = (stormHash(r.zw * 9.0 + fi).xy - 0.5) * (hn * hs * 0.35);
		// steep sides that taper a little, a rounded cauliflower dome on top
		float capH = min(bR * 1.1, bTop * 0.6);
		float x = max(hn - (bTop - capH), 0.0) / capH;
		float Rh = bR * (1.0 - 0.2 * hs) * sqrt(max(1.0 - x * x, 0.0)) *
			(0.85 + 0.3 * n.a);
		d = min(d, length(q - centre - off - lean) / max(Rh, 1.0));
	}
	// ragged outline from the 3D lumps; ragged and thin while dissolving
	d += (0.5 - lump) * mix(0.7, 1.0, fade);
	float core = 1.0 - smoothstep(0.75, 1.0, d);
	if (core <= 0.0)
		return 0.0;
	// flat base at the cloud base
	float grad = smoothstep(0.0, 0.04 * thick, hn);
	float c = clamp((core * grad * (0.5 + lump) - 0.35 - 0.45 * fade) * 2.5, 0.0, 1.0);
#ifdef STORM_DETAIL
	if (detail && c > 0.0) {
		vec3 dp = vec3(p.x, p.z, p.y) / DETAIL_PERIOD;
		// (not sheared with height like the layer's detail: towers are tall)
		dp.xy += cloudScroll.xy * 1.6;
		dp.z -= cloudEvolve.y * 8.0;
		vec4 dn = noise3(dp);
		float dfbm = dn.g * 0.625 + dn.b * 0.25 + dn.a * 0.125;
		// wispy base, crisp cauliflower top; fibrous while dissolving
		float dmod = mix(dfbm, 1.0 - dfbm, clamp(hn / thick * 1.5, 0.0, 1.0) * (1.0 - fade));
		c = clamp(remap(c, dmod * mix(0.4, 0.75, fade), 1.0, 0.0, 1.0), 0.0, 1.0);
	}
#endif
	return c * 1.2;
}

float layerDensity(vec3 p, float h, bool detail)
{
	if (h < 0.0 || h > 1.0)
		return 0.0;
	// wind shear: tops lean downwind
	vec3 ps = p;
	ps.xz += cloudVariation.zw * (h * (cloudLayer.y - cloudLayer.x) * 0.35);
	vec4 w = texture2D(weatherMap, ps.xz / WEATHER_PERIOD);
	vec4 lw = localWeather(w);
	float cov = coverageAt(w, lw.x);
	if (cov <= 0.0)
		return 0.0;

	// vertical profile: flat bases at slightly varying altitude, tapering
	// rounded tops; the cloud type decides the height
	float top = mix(0.4, 0.7, w.g);
	top = mix(top, 1.0, lw.y);
	top = mix(top, 0.32, lw.z);
	top = mix(top, 0.28 + 0.12 * w.b, lw.w);
	float hb = 0.1 * w.b * (1.0 - lw.z);
	float hr = (h - hb) / max(top - hb, 0.05);
	float grad = smoothstep(0.0, 0.07 / top, hr) * clamp(1.0 - hr, 0.0, 1.0) * 1.5;
	if (grad <= 0.0)
		return 0.0;

	vec4 n = noise3(vec3(ps.x, ps.z, ps.y) / SHAPE_PERIOD - vec3(0.0, 0.0, cloudEvolve.x));
	float wfbm = n.g * 0.625 + n.b * 0.25 + n.a * 0.125;
	float shape = n.r * 0.55 + wfbm * 0.45;
	// fair weather: small separate puffs from the finer Worley cells
	shape = mix(shape, n.b * 0.6 + n.r * 0.35 + n.a * 0.1, lw.w * 0.85);
	// sheets: broad, lumpy, more uniform
	shape = mix(shape, n.r * 0.35 + wfbm * 0.25 + 0.3, lw.z * 0.6);
	float base = clamp((shape - 0.28) / 0.45, 0.0, 1.0) * grad;
	float c = clamp(remap(base, 1.0 - cov, 1.0, 0.0, 1.0), 0.0, 1.0) * cov;

	if (detail && c > 0.0) {
		vec3 dp = vec3(p.x, p.z, p.y) / DETAIL_PERIOD;
		dp.xy += cloudScroll.xy * (0.6 + h);
		vec4 dn = noise3(dp);
		float dfbm = dn.g * 0.625 + dn.b * 0.25 + dn.a * 0.125;
		// wispy at the base, billowy at the top
		float dmod = mix(dfbm, 1.0 - dfbm, clamp(hr * 6.0, 0.0, 1.0));
		// erosion strength varies from cloud to cloud; sheets are softer
		float ero = mix(0.4, 0.75, w.b) * mix(1.0, 0.7, lw.z);
		c = clamp(remap(c, dmod * ero + 0.03, 1.0, 0.0, 1.0), 0.0, 1.0);
	}
	return c * (0.65 + 0.7 * w.b) * mix(1.0, 1.25, lw.y) * mix(1.0, 0.85, lw.w);
}

float cloudDensity(vec3 p, float h, bool detail)
{
	return max(layerDensity(p, h, detail), stormDensity(p, h, detail));
}

float hg(float cosT, float g)
{
	float g2 = g * g;
	return (1.0 - g2) / pow(1.0 + g2 - 2.0 * g * cosT, 1.5);
}

float phase(float cosT, float k)
{
	return mix(hg(cosT, 0.72 * k), hg(cosT, -0.2 * k), 0.35);
}

// Thin high cloud layer: a single textured plane, essentially free.
// Fibrous cirrus streaks stretched along x, or dappled altocumulus,
// with its own coverage field. Returns premultiplied light, transmittance.
vec4 cirrus(vec3 dir, float tTerrain, float cosT, vec3 ambTop)
{
	float yc = cloudLayer.y + max(cloudLayer.y - cloudLayer.x, 120.0) * 2.5;
	float cy = cloudCamera.y;
	if (cloudVariation.x <= 0.0 || dir.y < 0.015 || cy > yc)
		return vec4(0.0, 0.0, 0.0, 1.0);
	float t = (yc - cy) / dir.y;
	if (t > tTerrain && tTerrain < MAX_DIST)
		return vec4(0.0, 0.0, 0.0, 1.0);
	vec2 q = cloudCamera.xz + dir.xz * t;

	// where (and how much) high cloud there is: a different, slowly evolving
	// part of the regime field
	vec4 w = texture2D(weatherMap, q / WEATHER_PERIOD + vec2(0.37, 0.61));
	float amount = clamp(w.a + 0.25 * sin(cloudVariation.y * 2.0 + w.g * 6.2832) - 0.35, 0.0, 1.0)
		* cloudVariation.x;
	if (amount <= 0.0)
		return vec4(0.0, 0.0, 0.0, 1.0);

	// streaks: noise stretched 4:1, sheared fibres from the fine channels
	vec4 n = noise3(vec3(q.x / 2048.0, q.y / 512.0, 0.31) + vec3(cloudScroll.zw, 0.0));
	vec4 f = noise3(vec3(q.x / 1024.0 + n.r * 0.3, q.y / 192.0, 0.67) + vec3(cloudScroll.zw, 0.0));
	float fib = f.g * 0.6 + f.b * 0.4;
	float streak = smoothstep(0.35, 0.9, n.r * 0.75 + fib * 0.4 - (1.0 - amount) * 0.35);
	// dappled altocumulus where the type field says so
	float ac = smoothstep(0.55, 0.8, n.b * 0.6 + n.a * 0.5 - (1.0 - amount) * 0.3);
	float cover = mix(streak * (0.55 + 0.45 * fib), ac * 0.8, smoothstep(0.55, 0.75, w.g));
	float a = cover * amount * 0.6;
	// fade towards the horizon
	a *= smoothstep(0.015, 0.12, dir.y);
	if (a <= 0.001)
		return vec4(0.0, 0.0, 0.0, 1.0);

	// thin ice: strong forward scattering, little self shadowing
	vec3 col = cloudLightColor * (0.35 + 0.45 * hg(cosT, 0.6)) + ambTop * 1.1;
	float haze = 1.0 - exp(-t / 9000.0);
	col = mix(col, pow(cloudHorizon, vec3(2.2)), haze * 0.8);
	return vec4(col * a, 1.0 - a);
}

// Shared by both march segments (set in main)
float g_ph0, g_ph1, g_ph2, g_cosT;
vec3 g_ambTop, g_ambBottom;

// Raymarch [t0, t1] with `steps` samples, accumulating front to back.
// refine: march with coarse steps (up to `steps` * 4 iterations) through
// empty space and switch to fine steps at the first cloud (storm slab).
void marchSegment(vec3 dir, float t0, float t1, float steps, float jitter,
		bool refine, float maxDist, inout float T, inout vec3 L, inout float tSum, inout float wSum)
{
	float y0 = cloudLayer.x;
	float thickness = cloudLayer.y - cloudLayer.x;
	float lightStep0 = thickness * 0.07;
	// the light march must also climb through storm towers
	float hMax = cloudStorm.x > 0.0 ? cloudStorm.y : 1.0;
	// Adaptive steps: coarse through empty sky, fine inside clouds. Fixed
	// long steps sliced the clouds into visible layers (looking across
	// the layer they were up to ~190 nodes long).
	float coarseLen = refine ? clamp((t1 - t0) / steps, 20.0, 200.0)
		: clamp((t1 - t0) / steps, 6.0, 100.0);
	float budget = steps * (refine ? 4.0 : 3.0);
	float stepLen = coarseLen;
	bool coarse = true;
	float empty = 0.0;
	float t = t0 + stepLen * jitter;
	vec3 hor = pow(cloudHorizon, vec3(2.2));

	for (int i = 0; i < CLOUD_STEPS * 4; i++) {
		if (float(i) >= budget || t > t1)
			break;
		vec3 p = cloudCamera + dir * t;
		float h = (p.y - y0) / thickness;
		float dens = cloudDensity(p, h, true);
		if (coarse && dens > 0.002) {
			// hit a cloud: back up and continue with fine steps, small
			// enough to land near the cloud surface (which gets the
			// sunlight); a bit longer far away where clouds are small on
			// screen
			coarse = false;
			empty = 0.0;
			t = max(t - coarseLen * 0.75, t0);
			stepLen = clamp(max(coarseLen * 0.3, t * 0.004), 5.0, 25.0);
			continue;
		}
		if (!coarse) {
			// left the cloud: back to coarse steps after a few empty ones
			empty = dens > 0.002 ? 0.0 : empty + 1.0;
			if (empty >= 4.0) {
				coarse = true;
				stepLen = coarseLen;
			}
		}
		if (dens > 0.002) {
			// march towards the light with growing steps
			float od = 0.0;
			float ls = lightStep0;
			vec3 lp = p;
			for (int j = 0; j < CLOUD_LIGHT_STEPS; j++) {
				lp += cloudLightDir * ls;
				float lh = (lp.y - y0) / thickness;
				if (lh > hMax)
					break;
				od += cloudDensity(lp, lh, false) * ls;
				ls *= 1.9;
			}
			od *= EXTINCTION;

			// multiple scattering approximation (Wrenninge), 3 octaves
			float ms = exp(-od) * g_ph0 + 0.5 * exp(-od * 0.5) * g_ph1 +
				0.25 * exp(-od * 0.25) * g_ph2;
			// powder: dark crevices when looking away from the light
			float powder = 1.0 - exp(-dens * EXTINCTION * 50.0);
			ms *= mix(powder, 1.0, 0.5 + 0.5 * g_cosT) * 0.85 + 0.15;

			vec3 amb = mix(g_ambBottom, g_ambTop, clamp(h * 1.2, 0.0, 1.0)) * mix(0.55, 1.0, clamp(h * 1.5, 0.0, 1.0));
			// inside giant towers little skylight gets in: grey shaded
			// sides and dark bases instead of sky-blue
			float st = 0.0;
			if (h > 1.0) {
				st = 1.0;
			} else if (cloudStorm.x > 0.0) {
				float sd = stormDensity(p, h, false);
				if (sd > 0.0)
					st = step(layerDensity(p, h, false) + 0.001, sd);
			}
			if (st > 0.0) {
				float lum = dot(amb, vec3(0.2126, 0.7152, 0.0722));
				vec3 stormAmb = mix(amb, vec3(lum), 0.5) * mix(0.35, 0.7, clamp(h / 3.0, 0.0, 1.0));
				amb = mix(amb, stormAmb, st);
			}
			vec3 S = cloudLightColor * ms + amb;
			// lightning lights the cloud from inside
			S += vec3(0.75, 0.8, 1.0) * cloudWeather.y * 2.5 * (0.4 + 0.6 * exp(-od * 0.3));
			// aerial perspective: distant clouds fade into the horizon haze;
			// towering tops rise above most of it
			float haze = (1.0 - exp(-t / 3500.0)) * 0.85 *
				mix(1.0, 0.4, smoothstep(1.0, 4.0, h));
			S = mix(S, hor, haze);

			// distant clouds fade out before the march distance limit
			float sigma = dens * EXTINCTION * (1.0 - smoothstep(maxDist * 0.55, maxDist, t));
			float Tstep = exp(-sigma * stepLen);
			float wgt = T * (1.0 - Tstep);
			L += S * wgt;
			tSum += t * wgt;
			wSum += wgt;
			T *= Tstep;
			if (T < 0.015)
				break;
		}
		t += stepLen;
	}
}

void main(void)
{
	vec2 uv = varTexCoord.st;

	// farthest depth of the low-res pixel footprint, so terrain edges don't
	// cut holes into the clouds (the composite pass resolves the edge exactly)
	vec2 o = cloudLowResTexel * 0.25;
	float depth = max(
		max(texture2D(depthmap, uv + vec2(-o.x, -o.y)).r, texture2D(depthmap, uv + vec2(o.x, -o.y)).r),
		max(texture2D(depthmap, uv + vec2(-o.x, o.y)).r, texture2D(depthmap, uv + vec2(o.x, o.y)).r));

	vec2 ndc = uv * 2.0 - 1.0;
	vec4 farp = cloudInvViewProj * vec4(ndc, 1.0, 1.0);
	vec3 dir = normalize(farp.xyz / farp.w);

	float tTerrain = MAX_DIST;
	if (depth < 1.0) {
		vec4 pp = cloudInvViewProj * vec4(ndc, depth * 2.0 - 1.0, 1.0);
		tTerrain = length(pp.xyz / pp.w) / BS;
	}

	float y0 = cloudLayer.x;
	float y1 = cloudLayer.y;
	float cy = cloudCamera.y;

	float tEnter = 0.0;
	float tExit = MAX_DIST;
	if (abs(dir.y) > 1e-5) {
		float ta = (y0 - cy) / dir.y;
		float tb = (y1 - cy) / dir.y;
		tEnter = max(min(ta, tb), 0.0);
		tExit = max(ta, tb);
	} else if (cy < y0 || cy > y1) {
		tExit = -1.0;
	}
	tExit = min(tExit, min(tTerrain, MAX_DIST));

	if (cloudLayer.z <= 0.0) {
		gl_FragColor = vec4(0.0, 0.0, 0.0, 1.0);
		return;
	}
	// no march through the main layer, but the cirrus may still be visible
	bool marching = tExit > tEnter;
	if (!marching)
		tExit = tEnter;

	float cosT = dot(dir, cloudLightDir);
	g_ph0 = phase(cosT, 1.0);
	g_ph1 = phase(cosT, 0.5);
	g_ph2 = phase(cosT, 0.25);
	g_cosT = cosT;
	g_ambTop = pow(cloudAmbientTop, vec3(2.2));
	g_ambBottom = pow(cloudAmbientBottom, vec3(2.2));
	vec3 ambTop = g_ambTop;

	// interleaved gradient noise, animated per frame for the temporal pass
	vec2 pix = gl_FragCoord.xy + vec2(5.588238) * mod(cloudLayer.w, 64.0);
	float jitter = fract(52.9829189 * fract(dot(pix, vec2(0.06711056, 0.00583715))));

	float T = 1.0;
	vec3 L = vec3(0.0);
	float tSum = 0.0;
	float wSum = 0.0;

	// Giant cumulus towers above the layer: a second, coarser march through the
	// slab between the layer top and the highest storm top, in ray order.
	float sEnter = 0.0, sExit = -1.0;
	if (cloudStorm.x > 0.0) {
		float ys = y0 + (y1 - y0) * cloudStorm.y;
		if (abs(dir.y) > 1e-5) {
			float ta = (y1 - cy) / dir.y;
			float tb = (ys - cy) / dir.y;
			sEnter = max(min(ta, tb), 0.0);
			sExit = max(ta, tb);
		} else if (cy >= y1 && cy <= ys) {
			sExit = STORM_MAX_DIST;
		}
		sExit = min(sExit, depth < 1.0 ? tTerrain : STORM_MAX_DIST);
	}
	// Rain curtains: grey veils hanging under raining clouds, between the
	// camera (when below the clouds) and the cloud base
	if (cloudWeather.x > 0.0 && cy < y0) {
		float rEnd = min(dir.y > 1e-4 ? (y0 - cy) / dir.y : STORM_MAX_DIST,
			min(depth < 1.0 ? tTerrain : STORM_MAX_DIST, 9000.0));
		const int RAIN_STEPS = 10;
		float rStep = rEnd / float(RAIN_STEPS);
		vec3 rainCol = mix(g_ambBottom, pow(cloudHorizon, vec3(2.2)), 0.4) * 0.9;
		for (int i = 0; i < RAIN_STEPS; i++) {
			float t = (float(i) + jitter) * rStep;
			vec3 p = cloudCamera + dir * t;
			// rain falls (slanted a little by the wind) from the cloud
			// base above
			vec3 base = vec3(p.x, y0, p.z) - vec3(cloudVariation.z, 0.0, cloudVariation.w) * (y0 - p.y) * 0.25;
			float foot = cloudDensity(base + vec3(0.0, (y1 - y0) * 0.08, 0.0), 0.08, false);
			if (foot <= 0.05)
				continue;
			// streaky curtains, fading out close to the camera (there the
			// rain is drawn as particles) and towards the ground
			vec4 n = noise3(vec3(p.x / 160.0, p.z / 160.0, p.y / 900.0));
			float d = cloudWeather.x * smoothstep(0.05, 0.4, foot) * (0.45 + 0.55 * n.r) *
				smoothstep(40.0, 250.0, t);
			float sigma = d * 0.0035;
			float Ts = exp(-sigma * rStep);
			L += T * (1.0 - Ts) * rainCol;
			T *= Ts;
		}
	}

	bool storms = sExit > sEnter;
	if (storms && sEnter < tEnter) {
		marchSegment(dir, sEnter, sExit, float(STORM_STEPS), jitter, true, STORM_MAX_DIST, T, L, tSum, wSum);
		storms = false;
	}
	if (marching)
		marchSegment(dir, tEnter, tExit, float(CLOUD_STEPS), jitter, false, MAX_DIST, T, L, tSum, wSum);
	if (storms && T >= 0.015)
		marchSegment(dir, sEnter, sExit, float(STORM_STEPS), jitter, true, STORM_MAX_DIST, T, L, tSum, wSum);

	// high thin cirrus / altocumulus, behind the main layer
	vec4 ci = cirrus(dir, tTerrain, cosT, ambTop);
	L += T * ci.rgb;
	T *= ci.a;

	// server-controlled opacity
	L *= cloudMisc.x;
	T = mix(1.0, T, cloudMisc.x);

	gl_FragColor = vec4(L, T);
}
