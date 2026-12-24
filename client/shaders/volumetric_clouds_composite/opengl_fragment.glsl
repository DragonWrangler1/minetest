// Volumetric clouds: full resolution composite onto the scene.

#if defined(GL_ES) && defined(GL_FRAGMENT_PRECISION_HIGH)
precision highp float;
#endif
// Blending is dst = src.rgb + dst * src.a (set up by the engine).

#define cloudsTex texture0
#define depthmap texture1
#define weatherMap texture2
#define noiseAtlas texture3

uniform sampler2D cloudsTex;
uniform sampler2D depthmap;
uniform sampler2D weatherMap;
uniform sampler2D noiseAtlas;

uniform mat4 cloudInvViewProj;
uniform vec3 cloudCamera;
uniform vec4 cloudLayer;
uniform vec3 cloudLightDir;
uniform vec4 cloudMisc;
uniform vec4 cloudVariation;
uniform vec4 cloudStorm;
uniform vec4 cloudEvolve;

CENTROID_ VARYING_ mediump vec2 varTexCoord;

const float BS = 10.0;
const float WEATHER_PERIOD = 4096.0;
const float SHAPE_PERIOD = 256.0;
const float EXTINCTION = 0.2;

#if CLOUD_SHADOWS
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

// cheap version of the raymarch density: shape only
// (keep in sync with volumetric_clouds/opengl_fragment.glsl)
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

float shadowDensity(vec3 p, float h)
{
	vec3 ps = p;
	ps.xz += cloudVariation.zw * (h * (cloudLayer.y - cloudLayer.x) * 0.35);
	vec4 w = texture2D(weatherMap, ps.xz / WEATHER_PERIOD);
	vec4 lw = localWeather(w);
	float cov = max(smoothstep(1.0 - lw.x - 0.12, 1.0 - lw.x + 0.18, w.r), smoothstep(0.75, 1.0, lw.x));
	if (cov <= 0.0)
		return 0.0;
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
	shape = mix(shape, n.b * 0.6 + n.r * 0.35 + n.a * 0.1, lw.w * 0.85);
	shape = mix(shape, n.r * 0.35 + wfbm * 0.25 + 0.3, lw.z * 0.6);
	float base = clamp((shape - 0.28) / 0.45, 0.0, 1.0) * grad;
	float c = clamp((base - (1.0 - cov)) / max(cov, 1e-3), 0.0, 1.0) * cov;
	return c * (0.65 + 0.7 * w.b) * mix(1.0, 1.25, lw.y) * mix(1.0, 0.85, lw.w);
}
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
#endif


void main(void)
{
	vec2 uv = varTexCoord.st;
	vec4 clouds = texture2D(cloudsTex, uv);
	vec3 L = clouds.rgb;
	float T = clouds.a;
	float shadow = 1.0;

	float depth = texture2D(depthmap, uv).r;
	if (depth < 1.0) {
		vec2 ndc = uv * 2.0 - 1.0;
		vec4 pp = cloudInvViewProj * vec4(ndc, depth * 2.0 - 1.0, 1.0);
		vec3 rel = pp.xyz / pp.w / BS;
		float tTerrain = length(rel);
		vec3 dir = rel / tTerrain;

		// exact per-pixel test: is the terrain in front of the cloud layer?
		float y0 = cloudLayer.x;
		float y1 = cloudLayer.y;
		float cy = cloudCamera.y;
		float tEnter = 1e9;
		if (cy >= y0 && cy <= y1)
			tEnter = 0.0;
		else if (cy < y0 && dir.y > 0.0)
			tEnter = (y0 - cy) / dir.y;
		else if (cy > y1 && dir.y < 0.0)
			tEnter = (y1 - cy) / dir.y;
		if (tTerrain <= tEnter) {
			L = vec3(0.0);
			T = 1.0;
		}

#if CLOUD_SHADOWS
		// cloud shadows on the terrain, two samples through the layer
		if (cloudMisc.z > 0.0 && cloudLightDir.y > 0.05) {
			vec3 wp = cloudCamera + rel;
			if (wp.y < y0) {
				float thickness = y1 - y0;
				// Direction to the cloud that casts the shadow. With the sun
				// near the horizon it would be thousands of nodes away, and
				// the slightest change of the sun's angle would sweep the
				// shadows over the repeating clouds, racing across the land
				// again and again. Keep it within 2.5 times the height of
				// the clouds (the shadows still lean with the sun) and fade
				// them out as the sun gets low: its light is weak and
				// diffuse by then.
				vec2 slope = cloudLightDir.xz / cloudLightDir.y;
				float slopeLen = length(slope);
				if (slopeLen > 2.5)
					slope *= 2.5 / slopeLen;
				vec3 sdir = vec3(slope.x, 1.0, slope.y);
				float lowSun = smoothstep(0.05, 0.3, cloudLightDir.y);
				float od = 0.0;
				for (int i = 0; i < 2; i++) {
					float hh = 0.15 + 0.25 * float(i);
					float ty = y0 + thickness * hh;
					vec3 q = wp + sdir * (ty - wp.y);
					od += shadowDensity(q, hh);
				}
				od *= EXTINCTION * thickness * 0.5;
				// giant cumulus: the whole tower above shades the ground
				if (cloudStorm.x > 0.0) {
					float ty = y0 + thickness * 0.3;
					vec3 q = wp + sdir * (ty - wp.y);
					od += stormDensity(q, 0.3, false) * EXTINCTION * thickness * 2.0;
				}
				// A cloud only takes away the direct sunlight; the sky still
				// lights the ground, so even thick clouds darken it by at
				// most ~30%, with soft edges (od eased in)
				shadow = 1.0 - 0.3 * cloudMisc.z * lowSun * (1.0 - exp(-od * 0.8));
			}
		}
#endif
	}

	// back to the (gamma) colour space of the scene
	float a = 1.0 - T;
	vec3 col = a > 1e-4 ? L / a : vec3(0.0);
	col = pow(max(col, vec3(0.0)), vec3(1.0 / 2.2));
	gl_FragColor = vec4(col * a, T * shadow);
}
