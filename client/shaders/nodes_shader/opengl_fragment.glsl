#ifdef USE_ARRAY_TEXTURE
	uniform mediump sampler2DArray baseTexture;
#else
	uniform sampler2D baseTexture;
#endif
#define crackTexture texture1
// (liquids: layer 1 holds the refraction copy instead)
#define refractTexture texture1
uniform sampler2D crackTexture;

uniform vec3 dayLight;
uniform lowp vec4 fogColor;
uniform float fogDistance;
uniform float fogShadingParameter;

// The cameraOffset is the current center of the visible world.
uniform highp vec3 cameraOffset;
uniform vec3 cameraPosition;
uniform float animationTimer;
uniform float crackAnimationLength;
uniform float crackLevel;
uniform float crackTextureScale;

#ifdef ENABLE_DYNAMIC_SHADOWS
	// shadow texture
	uniform sampler2D ShadowMapSampler;
	// shadow uniforms
	uniform vec3 v_LightDirection;
	uniform float f_textureresolution;
	uniform mat4 m_ShadowViewProj;
	uniform float f_shadowfar;
	uniform float f_shadow_strength;
	uniform vec4 CameraPos;
	uniform float xyPerspectiveBias0;
	uniform float xyPerspectiveBias1;
	uniform vec3 shadow_tint;

	VARYING_ float adj_shadow_strength;
	VARYING_ float cosLight;
	VARYING_ float f_normal_length;
	VARYING_ vec3 shadow_position;
	VARYING_ float perspective_factor;
#endif


VARYING_ vec3 vNormal;
// World position in the visible world (i.e. relative to the cameraOffset.)
// This can be used for many shader effects without loss of precision.
// If the absolute position is required it can be calculated with
// cameraOffset + worldPosition (for large coordinates the limits of float
// precision must be considered).
VARYING_ vec3 worldPosition;

#ifdef ENABLE_PLANAR_REFLECTIONS
// x > 0.5 while the scene is drawn mirrored for the water reflection:
// drop everything below the water level y (BS, relative to cameraOffset)
uniform vec2 reflClip;
#endif
CENTROID_ VARYING_ lowp vec4 varColor;
CENTROID_ VARYING_ mediump vec2 varTexCoord;
// Conditional because 'flat' is not available on old GLSL
#ifdef USE_ARRAY_TEXTURE
flat VARYING_ uint varTexLayer;
#endif
CENTROID_ VARYING_ float nightRatio;

#ifdef ENABLE_WARM_LIGHTING
// How much of this fragment's light is moonlight (see vertex shader).
VARYING_ float vMoonlight;
#endif

#ifdef ENABLE_WATER_CAUSTICS
VARYING_ float vCaustics;
VARYING_ float vWaterDepth;

vec2 causticHash(vec2 p)
{
	p = mod(p, 289.0);
	return fract(sin(vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)))) * 43758.5453);
}

// Distance to the nearest edge of an animated cell pattern: the bright
// network of caustic lines lies along the edges. `w` is a phase in radians;
// only whole multiples of it are used, so the animation loops seamlessly
// when the animation timer wraps.
float causticCells(vec2 p, float w)
{
	vec2 ip = floor(p);
	vec2 fp = p - ip;
	float d1 = 8.0, d2 = 8.0;
	for (int j = -1; j <= 1; j++)
	for (int i = -1; i <= 1; i++) {
		vec2 g = vec2(float(i), float(j));
		vec2 h = causticHash(ip + g);
		vec2 o = 0.5 + 0.4 * sin(vec2(w, 2.0 * w) + 6.2831853 * h);
		float d = length(g + o - fp);
		if (d < d1) {
			d2 = d1;
			d1 = d;
		} else if (d < d2) {
			d2 = d;
		}
	}
	return d2 - d1;
}

// Caustics brightness at the point (nodes) where the sun ray entered the
// water. Mean about 0.25, sharp lines in shallow water, softer when deep.
float caustics(vec2 p, float depth)
{
	float w = animationTimer * 62.831853; // one cycle per 10 s
	// wavy lines: warp the domain with the waves
	p += 0.18 * sin(p.yx * 1.7 + vec2(w, -w));
	float width = 0.12 + 0.04 * depth;
	float a = 1.0 - smoothstep(0.0, width, causticCells(p * 0.55, w));
	float b = 1.0 - smoothstep(0.0, width * 1.3, causticCells(p * 0.85 + vec2(17.3, 5.1), -w));
	return a * a + 0.6 * b * b;
}
#endif
VARYING_ highp vec3 eyeVec;

#ifdef ENABLE_DYNAMIC_SHADOWS

// assuming near is always 1.0
float getLinearDepth()
{
	return 2.0 * f_shadowfar / (f_shadowfar + 1.0 - (2.0 * gl_FragCoord.z - 1.0) * (f_shadowfar - 1.0));
}

vec3 getLightSpacePosition()
{
	return shadow_position * 0.5 + 0.5;
}

#if __VERSION__ >= 130
#define mtsmoothstep smoothstep
#else
float mtsmoothstep(in float edge0, in float edge1, in float x)
{
	float t = clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}
#endif

float shadowCutoff(float x) {
	#if defined(ENABLE_TRANSLUCENT_FOLIAGE) && MATERIAL_TYPE == TILE_MATERIAL_WAVING_LEAVES
		return mtsmoothstep(0.0, 0.002, x);
	#else
		return step(0.0, x);
	#endif
}

#ifdef COLORED_SHADOWS

// c_precision of 128 fits within 7 base-10 digits
const float c_precision = 128.0;
const float c_precisionp1 = c_precision + 1.0;

float packColor(vec3 color)
{
	return floor(color.b * c_precision + 0.5)
		+ floor(color.g * c_precision + 0.5) * c_precisionp1
		+ floor(color.r * c_precision + 0.5) * c_precisionp1 * c_precisionp1;
}

vec3 unpackColor(float value)
{
	vec3 color;
	color.b = mod(value, c_precisionp1) / c_precision;
	color.g = mod(floor(value / c_precisionp1), c_precisionp1) / c_precision;
	color.r = floor(value / (c_precisionp1 * c_precisionp1)) / c_precision;
	return color;
}

vec4 getHardShadowColor(sampler2D shadowsampler, vec2 smTexCoord, float realDistance)
{
	vec4 texDepth = texture2D(shadowsampler, smTexCoord.xy).rgba;

	float visibility = shadowCutoff(realDistance - texDepth.r);
	vec4 result = vec4(visibility, vec3(0.0,0.0,0.0));//unpackColor(texDepth.g));
	if (visibility < 0.1) {
		visibility = shadowCutoff(realDistance - texDepth.b);
		result = vec4(visibility, unpackColor(texDepth.a));
	}
	return result;
}

#else

float getHardShadow(sampler2D shadowsampler, vec2 smTexCoord, float realDistance)
{
	float texDepth = texture2D(shadowsampler, smTexCoord.xy).r;
	float visibility = shadowCutoff(realDistance - texDepth);
	return visibility;
}

#endif


#if SHADOW_FILTER == 2
	#define PCFBOUND 2.0 // 5x5
	#define PCFSAMPLES 25
#elif SHADOW_FILTER == 1
	#define PCFBOUND 1.0 // 3x3
	#define PCFSAMPLES 9
#else
	#define PCFBOUND 0.0
	#define PCFSAMPLES 1
#endif

#ifdef COLORED_SHADOWS
float getHardShadowDepth(sampler2D shadowsampler, vec2 smTexCoord, float realDistance)
{
	vec4 texDepth = texture2D(shadowsampler, smTexCoord.xy);
	float depth = max(realDistance - texDepth.r, realDistance - texDepth.b);
	return depth;
}
#else
float getHardShadowDepth(sampler2D shadowsampler, vec2 smTexCoord, float realDistance)
{
	float texDepth = texture2D(shadowsampler, smTexCoord.xy).r;
	float depth = realDistance - texDepth;
	return depth;
}
#endif

#define BASEFILTERRADIUS 1.0

float getPenumbraRadius(sampler2D shadowsampler, vec2 smTexCoord, float realDistance)
{
	// Return fast if sharp shadows are requested
	if (PCFBOUND == 0.0 || SOFTSHADOWRADIUS <= 0.0)
		return 0.0;

	vec2 clampedpos;
	float y, x;
	float depth = getHardShadowDepth(shadowsampler, smTexCoord.xy, realDistance);
	// A factor from 0 to 1 to reduce blurring of short shadows
	float sharpness_factor = 1.0;
	// conversion factor from shadow depth to blur radius
	float depth_to_blur = f_shadowfar / SOFTSHADOWRADIUS / xyPerspectiveBias0;
	if (depth > 0.0 && f_normal_length > 0.0)
		// 5 is empirical factor that controls how fast shadow loses sharpness
		sharpness_factor = clamp(5.0 * depth * depth_to_blur, 0.0, 1.0);
	depth = 0.0;

	float world_to_texture = xyPerspectiveBias1 / perspective_factor / perspective_factor
			* f_textureresolution / 2.0 / f_shadowfar;
	float world_radius = 0.2; // shadow blur radius in world float coordinates, e.g. 0.2 = 0.02 of one node

	return max(BASEFILTERRADIUS * f_textureresolution / 4096.0,  sharpness_factor * world_radius * world_to_texture * SOFTSHADOWRADIUS);
}

#ifdef POISSON_FILTER
const vec2[64] poissonDisk = vec2[64](
	vec2(0.170019, -0.040254),
	vec2(-0.299417, 0.791925),
	vec2(0.645680, 0.493210),
	vec2(-0.651784, 0.717887),
	vec2(0.421003, 0.027070),
	vec2(-0.817194, -0.271096),
	vec2(-0.705374, -0.668203),
	vec2(0.977050, -0.108615),
	vec2(0.063326, 0.142369),
	vec2(0.203528, 0.214331),
	vec2(-0.667531, 0.326090),
	vec2(-0.098422, -0.295755),
	vec2(-0.885922, 0.215369),
	vec2(0.566637, 0.605213),
	vec2(0.039766, -0.396100),
	vec2(0.751946, 0.453352),
	vec2(0.078707, -0.715323),
	vec2(-0.075838, -0.529344),
	vec2(0.724479, -0.580798),
	vec2(0.222999, -0.215125),
	vec2(-0.467574, -0.405438),
	vec2(-0.248268, -0.814753),
	vec2(0.354411, -0.887570),
	vec2(0.175817, 0.382366),
	vec2(0.487472, -0.063082),
	vec2(0.355476, 0.025357),
	vec2(-0.084078, 0.898312),
	vec2(0.488876, -0.783441),
	vec2(0.470016, 0.217933),
	vec2(-0.696890, -0.549791),
	vec2(-0.149693, 0.605762),
	vec2(0.034211, 0.979980),
	vec2(0.503098, -0.308878),
	vec2(-0.016205, -0.872921),
	vec2(0.385784, -0.393902),
	vec2(-0.146886, -0.859249),
	vec2(0.643361, 0.164098),
	vec2(0.634388, -0.049471),
	vec2(-0.688894, 0.007843),
	vec2(0.464034, -0.188818),
	vec2(-0.440840, 0.137486),
	vec2(0.364483, 0.511704),
	vec2(0.034028, 0.325968),
	vec2(0.099094, -0.308023),
	vec2(0.693960, -0.366253),
	vec2(0.678884, -0.204688),
	vec2(0.001801, 0.780328),
	vec2(0.145177, -0.898984),
	vec2(0.062655, -0.611866),
	vec2(0.315226, -0.604297),
	vec2(-0.780145, 0.486251),
	vec2(-0.371868, 0.882138),
	vec2(0.200476, 0.494430),
	vec2(-0.494552, -0.711051),
	vec2(0.612476, 0.705252),
	vec2(-0.578845, -0.768792),
	vec2(-0.772454, -0.090976),
	vec2(0.504440, 0.372295),
	vec2(0.155736, 0.065157),
	vec2(0.391522, 0.849605),
	vec2(-0.620106, -0.328104),
	vec2(0.789239, -0.419965),
	vec2(-0.545396, 0.538133),
	vec2(-0.178564, -0.596057)
);

#ifdef COLORED_SHADOWS

vec4 getShadowColor(sampler2D shadowsampler, vec2 smTexCoord, float realDistance)
{
	float radius = getPenumbraRadius(shadowsampler, smTexCoord, realDistance);
	if (radius < 0.1) {
		// we are in the middle of even brightness, no need for filtering
		return getHardShadowColor(shadowsampler, smTexCoord.xy, realDistance);
	}

	vec2 clampedpos;
	vec4 visibility = vec4(0.0);
	float scale_factor = radius / f_textureresolution;

	int samples = (1 + 1 * int(SOFTSHADOWRADIUS > 1.0)) * PCFSAMPLES; // scale max samples for the soft shadows
	samples = int(clamp(pow(4.0 * radius + 1.0, 2.0), 1.0, float(samples)));
	int init_offset = int(floor(mod(((smTexCoord.x * 34.0) + 1.0) * smTexCoord.y, 64.0-float(samples))));
	int end_offset = int(samples) + init_offset;

	for (int x = init_offset; x < end_offset; x++) {
		clampedpos = poissonDisk[x] * scale_factor + smTexCoord.xy;
		visibility += getHardShadowColor(shadowsampler, clampedpos.xy, realDistance);
	}

	return visibility / float(samples);
}

#else

float getShadow(sampler2D shadowsampler, vec2 smTexCoord, float realDistance)
{
	float radius = getPenumbraRadius(shadowsampler, smTexCoord, realDistance);
	if (radius < 0.1) {
		// we are in the middle of even brightness, no need for filtering
		return getHardShadow(shadowsampler, smTexCoord.xy, realDistance);
	}

	vec2 clampedpos;
	float visibility = 0.0;
	float scale_factor = radius / f_textureresolution;

	int samples = (1 + 1 * int(SOFTSHADOWRADIUS > 1.0)) * PCFSAMPLES; // scale max samples for the soft shadows
	samples = int(clamp(pow(4.0 * radius + 1.0, 2.0), 1.0, float(samples)));
	int init_offset = int(floor(mod(((smTexCoord.x * 34.0) + 1.0) * smTexCoord.y, 64.0-float(samples))));
	int end_offset = int(samples) + init_offset;

	for (int x = init_offset; x < end_offset; x++) {
		clampedpos = poissonDisk[x] * scale_factor + smTexCoord.xy;
		visibility += getHardShadow(shadowsampler, clampedpos.xy, realDistance);
	}

	return visibility / float(samples);
}

#endif

#else
/* poisson filter disabled */

#ifdef COLORED_SHADOWS

vec4 getShadowColor(sampler2D shadowsampler, vec2 smTexCoord, float realDistance)
{
	float radius = getPenumbraRadius(shadowsampler, smTexCoord, realDistance);
	if (radius < 0.1) {
		// we are in the middle of even brightness, no need for filtering
		return getHardShadowColor(shadowsampler, smTexCoord.xy, realDistance);
	}

	vec2 clampedpos;
	vec4 visibility = vec4(0.0);
	float x, y;
	float bound = (1 + 0.5 * int(SOFTSHADOWRADIUS > 1.0)) * PCFBOUND; // scale max bound for soft shadows
	bound = clamp(0.5 * (4.0 * radius - 1.0), 0.5, bound);
	float scale_factor = radius / bound / f_textureresolution;
	float n = 0.0;

	// basic PCF filter
	for (y = -bound; y <= bound; y += 1.0)
	for (x = -bound; x <= bound; x += 1.0) {
		clampedpos = vec2(x,y) * scale_factor + smTexCoord.xy;
		visibility += getHardShadowColor(shadowsampler, clampedpos.xy, realDistance);
		n += 1.0;
	}

	return visibility / max(n, 1.0);
}

#else
float getShadow(sampler2D shadowsampler, vec2 smTexCoord, float realDistance)
{
	float radius = getPenumbraRadius(shadowsampler, smTexCoord, realDistance);
	if (radius < 0.1) {
		// we are in the middle of even brightness, no need for filtering
		return getHardShadow(shadowsampler, smTexCoord.xy, realDistance);
	}

	vec2 clampedpos;
	float visibility = 0.0;
	float x, y;
	float bound = (1 + 0.5 * int(SOFTSHADOWRADIUS > 1.0)) * PCFBOUND; // scale max bound for soft shadows
	bound = clamp(0.5 * (4.0 * radius - 1.0), 0.5, bound);
	float scale_factor = radius / bound / f_textureresolution;
	float n = 0.0;

	// basic PCF filter
	for (y = -bound; y <= bound; y += 1.0)
	for (x = -bound; x <= bound; x += 1.0) {
		clampedpos = vec2(x,y) * scale_factor + smTexCoord.xy;
		visibility += getHardShadow(shadowsampler, clampedpos.xy, realDistance);
		n += 1.0;
	}

	return visibility / max(n, 1.0);
}

#endif

#endif
#endif

// Materials worked out from the texture itself (no texture pack needed):
// relief from the brightness of the pixel art, shine from bright and
// speckled pixels, optional parallax. Needs screen derivatives.
// (one line: older GLSL has no line continuation)
#if defined(ENABLE_AUTO_MATERIALS) && (!defined(GL_ES) || __VERSION__ >= 300) && (MATERIAL_TYPE == TILE_MATERIAL_BASIC || MATERIAL_TYPE == TILE_MATERIAL_ALPHA || MATERIAL_TYPE == TILE_MATERIAL_OPAQUE || MATERIAL_TYPE == TILE_MATERIAL_PLAIN || MATERIAL_TYPE == TILE_MATERIAL_PLAIN_ALPHA || MATERIAL_TYPE == TILE_MATERIAL_WAVING_LEAVES)
#define AUTO_MATERIAL 1
uniform vec2 texelSize0;
#endif

#if defined(ENABLE_WATER_REFLECTIONS) || defined(ENABLE_NATURAL_LIGHTING) || defined(ENABLE_WATER_CAUSTICS) || defined(AUTO_MATERIAL) || defined(ENABLE_WEATHER_SURFACES) || defined(ENABLE_UNDERWATER_EFFECTS)
// Direction towards the sun (or moon at night), w = its glint intensity
uniform vec4 sunDirection;
// Sky color overhead (the fog color is the horizon color)
uniform vec3 skyZenithColor;
#endif

#ifdef ENABLE_NATURAL_LIGHTING
// Direct sunlight after the atmosphere (white at noon, golden near the
// horizon); a = how much the sun lights the world (0 at night).
uniform vec4 sunLightColor;
// Ambient light from the sky dome above / bounced off the ground below
uniform vec3 skyLightUp;
uniform vec3 skyLightDown;
// Direction towards the sun (also when the sun disc is hidden)
uniform vec3 sunLightDirection;
// Voxel sky light level (0..1) without the baked face shading
VARYING_ float vSkyLevel;
// How hazy the air is (0..1): aerial perspective and light shafts
uniform float atmosphereHaze;

// The atmosphere between the camera and a surface: the colour of the sky
// along the view direction, brightened towards the sun by forward
// scattering, and how much of it lies in front of the surface.
vec3 atmosphereColor(vec3 dir)
{
	float h = clamp(dir.y, 0.0, 1.0);
	vec3 c = mix(fogColor.rgb, skyZenithColor, pow(h, 0.5) * 0.6);
	float g = max(dot(dir, sunLightDirection), 0.0);
	float mie = 0.25 * pow(g, 6.0) + 0.5 * pow(g, 40.0);
	return c + sunLightColor.rgb * mie * sunLightColor.a * (0.5 + atmosphereHaze);
}

// Shade factor the mesh generator bakes into the vertex colour per face
// direction (see applyFacesShading() in mesh.cpp).
float bakedFaceShade(vec3 n)
{
	if (dot(n, n) < 1e-3)
		return 1.0;
	n = normalize(n);
	vec3 n2 = n * n;
	return n.y < 0.0 ?
		0.670820 * n2.x + 0.447213 * n2.y + 0.836660 * n2.z :
		0.670820 * n2.x + 1.000000 * n2.y + 0.836660 * n2.z;
}

// Natural daylight on a surface, relative to the classic baked lighting
// (which is multiplied by `baked`, the fake per-face shade).
// occlusion: 0 = in the sun, 1 = in shadow (shadowColor = light passing
// through translucent casters), gate: how well the voxel light says the
// surface can see the sun, amount: how much of the light is daylight.
vec3 naturalLight(vec3 n, float baked, float occlusion, vec3 shadowColor, float gate,
		float amount)
{
	if (amount <= 0.0)
		return vec3(1.0);
	bool hasNormal = dot(n, n) > 1e-4;
	vec3 nn = hasNormal ? normalize(n) : vec3(0.0, 1.0, 0.0);
	// surfaces without a normal (plants) are lit from all sides
	float ndl = hasNormal ? max(dot(nn, sunLightDirection), 0.0) : 0.55;

	// Hemisphere ambient: blue sky light from above, warm light bounced off
	// the sunlit ground from below.
	vec3 ambient = mix(skyLightDown, skyLightUp, nn.y * 0.5 + 0.5);
	// deep under overhangs the sky is barely seen: more neutral bounce light
	ambient = mix(vec3(dot(ambient, vec3(0.2126, 0.7152, 0.0722))), ambient,
		smoothstep(0.25, 0.9, vSkyLevel));

	vec3 direct = sunLightColor.rgb * (ndl * gate);
	direct *= mix(vec3(1.0), shadowColor, occlusion);

	vec3 light = (ambient + direct) / max(baked, 0.3);
	return mix(vec3(1.0), light, amount);
}
#endif

#if defined(ENABLE_WATER_REFLECTIONS) && MATERIAL_WATER_REFLECTIONS

#ifndef WATER_WAVE_LENGTH
#define WATER_WAVE_LENGTH 20.0
#define WATER_WAVE_SPEED 5.0
#define WATER_WAVE_HEIGHT 1.0
#endif

#if MATERIAL_TYPE == TILE_MATERIAL_LIQUID_TRANSPARENT || MATERIAL_TYPE == TILE_MATERIAL_WAVING_LIQUID_TRANSPARENT
#define WATER_TRANSLUCENT 1
#endif

// how much shore is around this point of the surface (0..1)
VARYING_ float vShore;

#ifdef WATER_TRANSLUCENT
// copy of the scene before the water was drawn (see g_refraction):
// (1/width, 1/height, 1 if available)
uniform vec3 refractParams;
#endif

vec4 perm(vec4 x)
{
	return mod(((x * 34.0) + 1.0) * x, 289.0);
}

// Value noise 0..1 (foam patterns)
float vnoise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	vec4 h = fract(sin(vec4(dot(i, vec2(127.1, 311.7)), dot(i + vec2(1.0, 0.0), vec2(127.1, 311.7)),
		dot(i + vec2(0.0, 1.0), vec2(127.1, 311.7)), dot(i + vec2(1.0, 1.0), vec2(127.1, 311.7)))) * 43758.5453);
	return mix(mix(h.x, h.y, f.x), mix(h.z, h.w, f.x), f.y);
}

// Corresponding gradient of snoise
vec3 gnoise(vec3 p)
{
    vec3 a = floor(p);
    vec3 d = p - a;
    vec3 dd = 6.0 * d * (1.0 - d);
    d = d * d * (3.0 - 2.0 * d);

    vec4 b = a.xxyy + vec4(0.0, 1.0, 0.0, 1.0);
    vec4 k1 = perm(b.xyxy);
    vec4 k2 = perm(k1.xyxy + b.zzww);

    vec4 c = k2 + a.zzzz;
    vec4 k3 = perm(c);
    vec4 k4 = perm(c + 1.0);

    vec4 o1 = fract(k3 * (1.0 / 41.0));
    vec4 o2 = fract(k4 * (1.0 / 41.0));

    vec4 o3 = o2 * d.z + o1 * (1.0 - d.z);
    vec2 o4 = o3.yw * d.x + o3.xz * (1.0 - d.x);

    vec4 dz1 = (o2 - o1) * dd.z;
    vec2 dz2 = dz1.yw * d.x + dz1.xz * (1.0 - d.x);

    vec2 dx = (o3.yw - o3.xz) * dd.x;

    return vec3(
        dx.y * d.y + dx.x * (1. - d.y),
        (o4.y - o4.x) * dd.y,
        dz2.y * d.y + dz2.x * (1. - d.y)
    );
}

// Slope of the ripples at p. `detail` (0..1) fades out the fine octaves in the
// distance where they would only alias.
vec2 waveSlope(vec3 p, float off, float detail)
{
	vec2 s = gnoise(p + vec3(0.0, 0.0, off)).xz * 0.4 +
		gnoise(2.0 * p + vec3(0.0, off, off)).xz * 0.2;
	if (detail > 0.01) {
		s += (gnoise(3.0 * p + vec3(0.0, off, off)).xz * 0.225 +
			gnoise(5.0 * p + vec3(-off, off * 1.3, 0.0)).xz * 0.15) * detail;
	}
	return s;
}

// Analytic sky along a direction (used when nothing on screen can be reflected)
vec3 skyAlong(vec3 dir)
{
	float h = clamp(dir.y, 0.0, 1.0);
	return mix(fogColor.rgb, skyZenithColor, pow(h, 0.5));
}

#ifdef ENABLE_SSR
// Copy of the previous frame: rgb = color, a = view depth (nodes)
#define sceneCapture texture2
uniform sampler2D sceneCapture;
uniform mat4 reflViewProj;
uniform vec3 reflOffsetDelta;
uniform float reflValid;
uniform vec2 cameraNearFar;
#ifdef ENABLE_PLANAR_REFLECTIONS
// the scene mirrored at the water level, drawn this frame (reduced size)
#define planarColor texture4
#define planarDepth texture5
uniform sampler2D planarColor;
uniform sampler2D planarDepth;
// water level y (BS, relative to cameraOffset), available, 1 / screen size
uniform vec4 planarParams;
#endif

#define SSR_STEPS 28
#define SSR_REFINE 6

vec2 captureUV(vec4 clip)
{
	return clip.xy / clip.w * 0.5 + 0.5;
}

// Soft fade towards the screen borders (wider at the top, where reflected
// rays usually leave the screen) so reflections dissolve into the sky
// fallback instead of being cut off.
float edgeFade(vec2 uv)
{
	vec2 lo = smoothstep(vec2(0.0), vec2(0.08, 0.04), uv);
	vec2 hi = smoothstep(vec2(0.0), vec2(0.08, 0.16), 1.0 - uv);
	return lo.x * lo.y * hi.x * hi.y;
}

float captureDepth(vec2 uv)
{
	return texture2D(sceneCapture, uv).a * 10.0;
}

// March the reflected ray through the previous frame's depth.
// The ray is traced against the flat (undisturbed) water surface, which keeps
// the hit stable from frame to frame; ripples are applied afterwards as a
// small offset of the lookup.
// Returns the hit position in the capture (xy), confidence (z) and the depth
// of the hit (w, BS units).
vec4 traceScreenSpace(vec3 P, vec3 R)
{
	float stepLen = 2.0;
	float tPrev = 0.0;
	float t = stepLen;
	for (int i = 0; i < SSR_STEPS; i++) {
		vec4 c = reflViewProj * vec4(P + R * t, 1.0);
		if (c.w < 1.0)
			break;
		vec2 uv = captureUV(c);
		if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
			// left the screen: report where (for the edge fallback), only
			// for rays that travelled a little and leave sideways/bottom
			// (the top edge is mostly sky, which the fallback already is)
			if (i > 2 && uv.y < 0.9)
				return vec4(clamp(uv, vec2(0.002), vec2(0.998)), -0.45, 0.0);
			break;
		}
		float sceneDepth = captureDepth(uv);
		float diff = c.w - sceneDepth;
		// Behind something: accept if it's not much thicker than our step.
		// Close above the water, a ray that ends up behind the visible
		// surface has entered the shore/terrain (whose hidden faces it would
		// reflect), so accept those too instead of showing sky (but not
		// when the occluder is far in front, e.g. the wielded item).
		float thickness = (t - tPrev) * 1.5 + 6.0;
		if (R.y * t < 25.0 && sceneDepth > c.w * 0.6)
			thickness = 1e5;
		if (diff > 0.0 && diff < thickness) {
			// refine the hit by bisection
			float a = tPrev, b = t;
			float hitDepth = c.w;
			for (int j = 0; j < SSR_REFINE; j++) {
				float m = 0.5 * (a + b);
				vec4 cm = reflViewProj * vec4(P + R * m, 1.0);
				vec2 um = captureUV(cm);
				if (cm.w > captureDepth(um)) {
					b = m;
					uv = um;
					hitDepth = cm.w;
				} else {
					a = m;
				}
			}
			// fade out hits at the end of the march range as well
			float far = 1.0 - smoothstep(0.7, 1.0, float(i) / float(SSR_STEPS));
			return vec4(uv, edgeFade(uv) * far, hitDepth);
		}
		tPrev = t;
		t += stepLen;
		stepLen *= 1.25;
	}
	return vec4(0.0);
}
#endif

#endif

// maps [0, N] to [0, 1] like GL_REPEAT would
vec2 uv_repeat(vec2 v)
{
	if (v.x > 1.0)
		v.x = fract(v.x);
	if (v.y > 1.0)
		v.y = fract(v.y);
	return v;
}

#ifdef ENABLE_UNDERWATER_EFFECTS
// colour of the lit water around the camera, a = 1 when the camera is in it
uniform vec4 underwaterColor;

float uwHash(vec2 p)
{
	return fract(sin(dot(p, vec2(41.3, 289.1))) * 15731.743);
}

float uwNoise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(uwHash(i), uwHash(i + vec2(1.0, 0.0)), f.x),
		mix(uwHash(i + vec2(0.0, 1.0)), uwHash(i + vec2(1.0, 1.0)), f.x), f.y);
}
#endif

#ifdef ENABLE_WEATHER_SURFACES
uniform vec4 weatherParams; // wetness, puddles, snow, rain
uniform float lightningFlash;
VARYING_ float vRainExposure;

float wxHash(vec2 p)
{
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float wxNoise(vec2 p)
{
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(wxHash(i), wxHash(i + vec2(1.0, 0.0)), f.x),
		mix(wxHash(i + vec2(0.0, 1.0)), wxHash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// expanding ring ripples of rain drops on puddles (normal offset xz)
vec2 rainRipples(vec2 p, float t)
{
	vec2 acc = vec2(0.0);
	vec2 cell = floor(p);
	for (int j = -1; j <= 1; j++)
	for (int i = -1; i <= 1; i++) {
		vec2 c = cell + vec2(float(i), float(j));
		float h = wxHash(c);
		vec2 centre = c + vec2(wxHash(c + 7.1), wxHash(c + 3.7));
		float age = fract(t * 1.3 + h);
		vec2 d = p - centre;
		float r = length(d);
		float ring = sin((r - age * 0.6) * 40.0) * (1.0 - age) *
			smoothstep(0.08, 0.0, abs(r - age * 0.6));
		acc += d / max(r, 1e-3) * ring;
	}
	return acc;
}
#endif

#ifdef AUTO_MATERIAL
vec4 sampleBase(vec2 t)
{
#ifdef USE_ARRAY_TEXTURE
	return texture(baseTexture, vec3(t, float(varTexLayer)));
#else
	return texture2D(baseTexture, t);
#endif
}

float texHeight(vec2 t)
{
	vec4 c = sampleBase(t);
	return dot(c.rgb, vec3(0.2126, 0.7152, 0.0722)) * step(0.5, c.a);
}

// Tangent frame from screen derivatives (no tangents in the mesh)
void cotangentFrame(vec3 N, vec3 p, vec2 t, out vec3 T, out vec3 B)
{
	vec3 dp1 = dFdx(p);
	vec3 dp2 = dFdy(p);
	vec2 dt1 = dFdx(t);
	vec2 dt2 = dFdy(t);
	vec3 dp2perp = cross(dp2, N);
	vec3 dp1perp = cross(N, dp1);
	T = dp2perp * dt1.x + dp1perp * dt2.x;
	B = dp2perp * dt1.y + dp1perp * dt2.y;
	float invmax = inversesqrt(max(max(dot(T, T), dot(B, B)), 1e-12));
	T *= invmax;
	B *= invmax;
}
#endif

void main(void)
{
#ifdef ENABLE_PLANAR_REFLECTIONS
	if (reflClip.x > 0.5 && worldPosition.y < reflClip.y + 0.05)
		discard;
#endif
	vec2 uv = varTexCoord.st;
	// how much direct sun/moon light reaches this fragment (for glints)
	float sunVisibility = 1.0;
	vec3 matNormal = vNormal;
#ifdef AUTO_MATERIAL
	float matShine = 0.0;
	float matCavity = 0.0;
	vec3 matT = vec3(0.0), matB = vec3(0.0);
	// one pixel of the original art (textures are usually upscaled 16px)
	vec2 artPx = texelSize0 * max(floor(1.0 / max(texelSize0.x, 1e-4) / 16.0), 1.0);
	// fade out where the art is smaller than a screen pixel (only noise)
	float uvPerPx = max(length(dFdx(uv)), length(dFdy(uv)));
	float matFade = 1.0 - smoothstep(0.6, 1.6, uvPerPx / max(artPx.x, 1e-6));
	bool matOn = dot(vNormal, vNormal) > 1e-4 && matFade > 0.0;
	if (matOn) {
		cotangentFrame(normalize(vNormal), worldPosition, uv, matT, matB);
#ifdef ENABLE_PARALLAX
		// Parallax occlusion: darker pixels lie deeper, so the art looks
		// carved in (mortar between bricks, gaps in cobble).
		vec3 Nn = normalize(vNormal);
		vec3 V = normalize(cameraPosition - (worldPosition + cameraOffset));
		vec3 Vt = vec3(dot(V, matT), dot(V, matB), dot(V, Nn));
		const float PARALLAX_DEPTH = 0.06; // of a tile (~1 art pixel)
		vec2 stepUV = -Vt.xy / max(Vt.z, 0.25) * PARALLAX_DEPTH / 10.0;
		float layer = 1.0;
		vec2 puv = uv;
		float h = texHeight(puv);
		for (int i = 0; i < 10; i++) {
			if (h >= layer)
				break;
			layer -= 0.1;
			puv += stepUV;
			h = texHeight(puv);
		}
		uv = mix(uv, puv, matFade);
#endif
	}
#endif

#ifdef USE_ARRAY_TEXTURE
	vec4 base = texture(baseTexture, vec3(uv, float(varTexLayer))).rgba;
#else
	vec4 base = texture2D(baseTexture, uv).rgba;
#endif

#ifdef AUTO_MATERIAL
	if (matOn) {
		float hc = dot(base.rgb, vec3(0.2126, 0.7152, 0.0722));
		float hx1 = texHeight(uv + vec2(artPx.x, 0.0));
		float hx0 = texHeight(uv - vec2(artPx.x, 0.0));
		float hy1 = texHeight(uv + vec2(0.0, artPx.y));
		float hy0 = texHeight(uv - vec2(0.0, artPx.y));
		vec3 Nn = normalize(vNormal);
		// bevels along the edges of the pixel art
		vec2 grad = vec2(hx1 - hx0, hy1 - hy0) * 3.0 * matFade;
		matNormal = normalize(Nn - (matT * grad.x + matB * grad.y));
		// shine: bright, smooth pixels (glass, quartz, ice) and pixels much
		// brighter than their neighbours (ore specks, metal) glint;
		// dark, busy or leafy surfaces stay matte
		float avg = 0.25 * (hx1 + hx0 + hy1 + hy0);
		float sat = max(base.r, max(base.g, base.b)) - min(base.r, min(base.g, base.b));
		float speck = clamp((hc - avg) * 3.0, 0.0, 1.0);
		matShine = 0.03 + 0.25 * smoothstep(0.6, 0.95, hc) * (1.0 - sat) + 0.6 * speck;
#if MATERIAL_TYPE == TILE_MATERIAL_WAVING_LEAVES
		matShine *= 0.25;
#endif
		matShine *= matFade;
		// recessed pixels (darker than around them) get less light
		matCavity = clamp((avg - hc) * 2.5, 0.0, 1.0) * matFade;
	}
#endif

	// Handle transparency by discarding pixel as appropriate.
#ifdef USE_DISCARD
	if (base.a == 0.0)
		discard;
#endif
#ifdef USE_DISCARD_REF
	if (base.a < 0.5)
		discard;
#endif

	// Apply crack overlay
	float crack_progress = min(crackLevel, crackAnimationLength - 1.0);
	if (crack_progress >= 0.0) {
		// undo scaling of e.g. world-aligned nodes
		vec2 orig_uv = uv_repeat(uv * vec2(crackTextureScale));

		vec2 cuv_offset = vec2(0.0, crack_progress / crackAnimationLength);
		vec2 cuv_factor = vec2(1.0, 1.0 / crackAnimationLength);
		vec4 crack = texture2D(crackTexture, cuv_offset + orig_uv * cuv_factor);
		base = mix(base, crack, crack.a);
	}

	vec4 col = vec4(base.rgb * varColor.rgb, 1.0);
#ifdef AUTO_MATERIAL
	col.rgb *= 1.0 - 0.3 * matCavity;
#endif

#ifdef ENABLE_WARM_LIGHTING
	// Moonlit (scotopic) vision: texture colors fade towards grey under the
	// blue moonlight, so the whole landscape reads as moonlit instead of black.
	col.rgb = mix(col.rgb, dot(base.rgb, vec3(0.2126, 0.7152, 0.0722)) * varColor.rgb,
		vMoonlight * 0.7);
#endif

#ifdef ENABLE_NATURAL_LIGHTING
	bool naturalDone = false;
#endif

#ifdef ENABLE_DYNAMIC_SHADOWS
	// Fragment normal, can differ from vNormal which is derived from vertex normals.
	vec3 fNormal = vNormal;

	if (f_shadow_strength > 0.0) {
		float shadow_int = 0.0;
		vec3 shadow_color = vec3(0.0, 0.0, 0.0);
		vec3 posLightSpace = getLightSpacePosition();

		float distance_rate = (1.0 - pow(clamp(2.0 * length(posLightSpace.xy - 0.5),0.0,1.0), 10.0));
		if (max(abs(posLightSpace.x - 0.5), abs(posLightSpace.y - 0.5)) > 0.5)
			distance_rate = 0.0;
		float f_adj_shadow_strength = max(adj_shadow_strength - mtsmoothstep(0.9, 1.1, posLightSpace.z),0.0);

		if (distance_rate > 1e-7) {

#ifdef COLORED_SHADOWS
			vec4 visibility;
			if (cosLight > 0.0 || f_normal_length < 1e-3)
				visibility = getShadowColor(ShadowMapSampler, posLightSpace.xy, posLightSpace.z);
			else
				visibility = vec4(1.0, 0.0, 0.0, 0.0);
			shadow_int = visibility.r;
			shadow_color = visibility.gba;
#else
			if (cosLight > 0.0 || f_normal_length < 1e-3)
				shadow_int = getShadow(ShadowMapSampler, posLightSpace.xy, posLightSpace.z);
			else
				shadow_int = 1.0;
#endif
			shadow_int *= distance_rate;
			shadow_int = clamp(shadow_int, 0.0, 1.0);

		}

		// turns out that nightRatio falls off much faster than
		// actual brightness of artificial light in relation to natual light.
		// Power ratio was measured on torches in MTG (brightness = 14).
		float adjusted_night_ratio = pow(max(0.0, nightRatio), 0.6);

		float shadow_uncorrected = shadow_int;

		// Apply self-shadowing when light falls at a narrow angle to the surface
		// Cosine of the cut-off angle.
		const float self_shadow_cutoff_cosine = 0.035;
		if (f_normal_length != 0.0 && cosLight < self_shadow_cutoff_cosine) {
			shadow_int = max(shadow_int, 1.0 - clamp(cosLight, 0.0, self_shadow_cutoff_cosine)/self_shadow_cutoff_cosine);
			shadow_color = mix(vec3(0.0), shadow_color, min(cosLight, self_shadow_cutoff_cosine)/self_shadow_cutoff_cosine);

#if (MATERIAL_TYPE == TILE_MATERIAL_WAVING_LEAVES || MATERIAL_TYPE == TILE_MATERIAL_WAVING_PLANTS)
			// Prevents foliage from becoming insanely bright outside the shadow map.
			shadow_uncorrected = mix(shadow_int, shadow_uncorrected, clamp(distance_rate * 4.0 - 3.0, 0.0, 1.0));
#endif
		}

#ifdef ENABLE_NATURAL_LIGHTING
		float shadow_int_raw = shadow_int;
#endif
		shadow_int *= f_adj_shadow_strength;
		sunVisibility = max(1.0 - shadow_uncorrected, 0.0);

#ifdef ENABLE_NATURAL_LIGHTING
		{
			// Natural daylight: shadows block the direct sun (the server
			// intensity sets how completely), the blue sky fills them.
			float amount = sunLightColor.a * (1.0 - adjusted_night_ratio);
			float occl = 0.0;
			// the shadow map follows the moon at night: no sun occlusion then
			if (dot(-v_LightDirection, sunLightDirection) > 0.9 && adj_shadow_strength > 0.0)
				occl = shadow_int_raw * clamp(0.5 + 1.5 * f_shadow_strength, 0.0, 1.0) *
					f_adj_shadow_strength / adj_shadow_strength;
			col.rgb *= naturalLight(matNormal, bakedFaceShade(vNormal), clamp(occl, 0.0, 1.0),
				shadow_color, smoothstep(0.45, 0.85, vSkyLevel), amount);
			// the classic shadow darkening only applies to the remaining share
			shadow_int *= 1.0 - amount;
			naturalDone = true;
		}
#endif

		// calculate fragment color from components:
		col.rgb =
				adjusted_night_ratio * col.rgb + // artificial light
				(1.0 - adjusted_night_ratio) * ( // natural light
						col.rgb * (1.0 - shadow_int * (1.0 - shadow_color) * (1.0 - shadow_tint)) +  // filtered texture color
						dayLight * shadow_color * shadow_int);                 // reflected filtered sunlight/moonlight


		vec3 reflect_ray = -normalize(v_LightDirection - fNormal * dot(v_LightDirection, fNormal) * 2.0);

		vec3 viewVec = normalize(worldPosition + cameraOffset - cameraPosition);


#if (defined(ENABLE_NODE_SPECULAR) && !MATERIAL_WATER_REFLECTIONS && !defined(AUTO_MATERIAL))
		// Apply specular to blocks.
		if (dot(v_LightDirection, vNormal) < 0.0) {
			float intensity = 2.0 * (1.0 - (base.r * varColor.r));
			const float specular_exponent = 5.0;
			const float fresnel_exponent =  4.0;

			col.rgb +=
				intensity * dayLight * (1.0 - nightRatio) * (1.0 - shadow_uncorrected) * f_adj_shadow_strength *
				pow(max(dot(reflect_ray, viewVec), 0.0), fresnel_exponent) * pow(1.0 - abs(dot(viewVec, fNormal)), specular_exponent);
		}
#endif

#if (MATERIAL_TYPE == TILE_MATERIAL_WAVING_PLANTS || MATERIAL_TYPE == TILE_MATERIAL_WAVING_LEAVES) && defined(ENABLE_TRANSLUCENT_FOLIAGE)
		// Simulate translucent foliage.
		col.rgb += 4.0 * dayLight * base.rgb * normalize(base.rgb * varColor.rgb * varColor.rgb) * f_adj_shadow_strength * pow(max(-dot(v_LightDirection, viewVec), 0.0), 4.0) * max(1.0 - shadow_uncorrected, 0.0);
#endif
	}
#endif

#ifdef ENABLE_NATURAL_LIGHTING
	if (!naturalDone) {
		// No shadow map: the voxel sunlight tells whether the sun is seen.
		col.rgb *= naturalLight(matNormal, bakedFaceShade(vNormal), 0.0, vec3(0.0),
			smoothstep(0.84, 0.98, vSkyLevel),
			sunLightColor.a * (1.0 - pow(max(nightRatio, 0.0), 0.6)));
	}
#endif

#ifdef AUTO_MATERIAL
	// sun glints on shiny pixels
	if (matOn && matShine > 0.0 && sunDirection.w > 0.0) {
		vec3 V = normalize(cameraPosition - (worldPosition + cameraOffset));
		vec3 Hv = normalize(V + sunDirection.xyz);
		float ndh = max(dot(matNormal, Hv), 0.0);
		float ndl = max(dot(matNormal, sunDirection.xyz), 0.0);
		float fres = 0.04 + 0.96 * pow(1.0 - max(dot(V, Hv), 0.0), 5.0);
		float lobe = pow(ndh, mix(24.0, 160.0, matShine)) * mix(1.0, 6.0, matShine);
#ifdef ENABLE_NATURAL_LIGHTING
		vec3 sunCol = sunLightColor.rgb;
		// (only where the sky is seen: no glints deep in caves)
		float skyK = smoothstep(0.45, 0.85, vSkyLevel);
#else
		vec3 sunCol = dayLight;
		float skyK = 1.0;
#endif
		col.rgb += sunCol * (lobe * fres * ndl * matShine * sunVisibility * sunDirection.w *
			(1.0 - nightRatio) * skyK);
	}
#endif

#if defined(ENABLE_WATER_CAUSTICS) && MATERIAL_TYPE != TILE_MATERIAL_LIQUID_TRANSPARENT && MATERIAL_TYPE != TILE_MATERIAL_LIQUID_OPAQUE && MATERIAL_TYPE != TILE_MATERIAL_WAVING_LIQUID_TRANSPARENT && MATERIAL_TYPE != TILE_MATERIAL_WAVING_LIQUID_OPAQUE
	// Water caustics: sunlight focused by the waves. The pattern is found
	// where the sun ray entered the water, so it slides with the sun angle.
	if (vCaustics > 0.01) {
		vec3 P = (worldPosition + cameraOffset) / 10.0;
		vec3 L = length(sunDirection.xyz) > 1e-3 ? normalize(sunDirection.xyz) : vec3(0.0, 1.0, 0.0);
#ifdef ENABLE_NATURAL_LIGHTING
		vec3 causticLight = sunLightColor.rgb * 1.6;
#else
		vec3 causticLight = dayLight;
#endif
		vec2 entry = P.xz + L.xz / max(L.y, 0.25) * vWaterDepth;
		float c = caustics(entry, vWaterDepth);
		// further away the fine lines would only shimmer: fade to their
		// average brightness
		c = mix(c, 0.25, smoothstep(8.0, 30.0, length(eyeVec) / 10.0));
		vec3 N = length(vNormal) > 1e-3 ? normalize(vNormal) : vec3(0.0, 1.0, 0.0);
		// floors catch the most, walls some, ceilings none
		float facing = clamp(dot(N, L) * 0.8 + 0.2, 0.0, 1.0);
		// fades with depth as the light spreads and is absorbed
		float strength = vCaustics * facing * 0.6 / (1.0 + 0.3 * vWaterDepth);
		// the light has passed through the water: slightly blue-green
		col.rgb += base.rgb * causticLight * vec3(0.8, 1.0, 0.95) * (c - 0.2) * strength;
		col.rgb = max(col.rgb, vec3(0.0));
	}
#endif

	float alpha = base.a;
#if defined(ENABLE_WATER_REFLECTIONS) && MATERIAL_WATER_REFLECTIONS
	{
		vec3 P = worldPosition + cameraOffset;
		vec3 toFrag = P - cameraPosition;
		float dist = length(toFrag);
		vec3 V = toFrag / max(dist, 1e-3);
		vec3 N = length(vNormal) > 1e-3 ? normalize(vNormal) : vec3(0.0, 1.0, 0.0);

		// Only the upper side of the surface reflects; seen from below
		// (e.g. underwater) keep the plain look.
		if (dot(V, N) < 0.0 && N.y > 0.2) {
			// Flat surface normal (includes the large, smooth waves of waving
			// liquids). Reflections are traced with it so they stay stable.
			vec3 Nflat = N;
			vec3 Rflat = reflect(V, Nflat);
			Rflat.y = max(Rflat.y, 0.01);
			Rflat = normalize(Rflat);

			// animated ripples (normal mapping from the gradient of a noise).
			// They are kept subtle and fade out with distance, where the
			// noise would only alias into sparkles; far water is glassy.
			vec3 wavePos = P * vec3(2.0, 0.0, 2.0);
			wavePos.x /= WATER_WAVE_LENGTH * 3.0;
			wavePos.z /= WATER_WAVE_LENGTH * 2.0;
			float off = animationTimer * WATER_WAVE_SPEED * 10.0;
			float detail = clamp(1.0 - dist / 400.0, 0.0, 1.0);
			// approximate size of a pixel on the surface, in ripple units
			// (grows with distance and at grazing angles): fade where the
			// ripples would be under-sampled
			float footprint = dist * 7.5e-5 / max(-dot(V, Nflat), 0.05);
			float rippleFade = detail * (1.0 - smoothstep(0.08, 0.35, footprint));
			vec2 slope = waveSlope(wavePos, off, rippleFade);
			float amp = 0.07 * mix(0.15, 1.0, rippleFade) * clamp(WATER_WAVE_HEIGHT, 0.3, 2.0);
			N = normalize(N + vec3(slope.x, 0.0, slope.y) * amp * N.y);

			vec3 R = reflect(V, N);
			// keep reflected rays above the surface
			R.y = max(R.y, 0.01);
			R = normalize(R);
			float cosTheta = clamp(-dot(V, N), 0.0, 1.0);
			// Fresnel for water (F0 = 0.02): see-through when looking straight
			// down, a mirror at grazing angles. Schlick-like curve with a softer
			// falloff (exponent 3 instead of 5) so that calm water seen from a
			// typical player height already reads as glassy and reflective.
			float fresnel = 0.02 + 0.98 * pow(1.0 - cosTheta, 3.0);

			// what is reflected: sky, or the scene via screen-space reflections
			vec3 reflection = skyAlong(R);
			vec3 body = col.rgb;
			float foam = 0.0;
			// for refraction: water thickness along the view (nodes) and
			// depth of what is seen through the water (BS), if known
			float waterThick = 2.0;
			float behindDepth = -1.0;
			vec2 captureUVHere = vec2(0.0);
#ifdef WATER_TRANSLUCENT
			float absorb = alpha;
#else
			float absorb = 1.0;
#endif
#ifdef ENABLE_SSR
			if (reflValid > 0.5) {
				vec3 Pc = worldPosition + reflOffsetDelta;
				// ripple distortion of the lookup, in capture UV
				vec2 distort = slope * amp * 0.08;
				// sky (and far terrain/clouds) visible on screen along R
				vec4 ci = reflViewProj * vec4(Rflat, 0.0);
				if (ci.w > 0.0) {
					vec2 uvi = captureUV(ci) + distort;
					if (uvi.x > 0.0 && uvi.y > 0.0 && uvi.x < 1.0 && uvi.y < 1.0) {
						vec4 farCol = texture2D(sceneCapture, uvi);
						float w = edgeFade(uvi) * smoothstep(40.0, 80.0, farCol.a);
						reflection = mix(reflection, farCol.rgb, w);
					}
				}
#ifdef ENABLE_PLANAR_REFLECTIONS
				// Water at the mirrored level: the mirrored scene, lined up
				// with this pixel, shows what the surface reflects, including
				// what is off screen or faces away from the camera
				float planarW = 0.0;
				vec3 planarCol = vec3(0.0);
				if (planarParams.y > 0.5 && abs(worldPosition.y - planarParams.x) < 3.0) {
					vec2 suv = clamp(gl_FragCoord.xy * planarParams.zw + distort * 2.5,
						vec2(0.001), vec2(0.999));
					if (texture2D(planarDepth, suv).r < 1.0) {
						planarCol = texture2D(planarColor, suv).rgb;
						planarW = 1.0;
					}
				}
				// (sky pixels keep the screen-space sky and clouds below)
				vec4 hit = planarW > 0.5 ? vec4(0.0) : traceScreenSpace(Pc, Rflat);
#else
				vec4 hit = traceScreenSpace(Pc, Rflat);
#endif
				if (hit.z < 0.0) {
					// the ray left the screen: stretch what is at the screen
					// edge where it left (better than only sky)
					vec3 edgeCol = texture2D(sceneCapture, hit.xy).rgb;
					reflection = mix(reflection, edgeCol, -hit.z);
				} else if (hit.z > 0.0) {
					// distort, but never pick up something in front of the
					// reflected object (that would ghost the foreground)
					vec2 uvd = clamp(hit.xy + distort, vec2(0.0), vec2(1.0));
					float dd = captureDepth(uvd);
					vec2 uvr = dd < hit.w * 0.8 ? hit.xy : uvd;
					reflection = mix(reflection, texture2D(sceneCapture, uvr).rgb, hit.z);
				}
#ifdef ENABLE_PLANAR_REFLECTIONS
				reflection = mix(reflection, planarCol, planarW);
#endif

#ifdef WATER_TRANSLUCENT
				// water depth along the view ray -> absorption (clear shallows,
				// dark deep water). Water doesn't write depth, so the capture
				// holds the depth of the ground below.
				vec4 cs = reflViewProj * vec4(Pc, 1.0);
				vec2 uvs = captureUV(cs);
				float ground = texture2D(sceneCapture, uvs).a;
				float thickness = max(ground - cs.w * 0.1, 0.0);
				waterThick = thickness;
				captureUVHere = uvs;
				behindDepth = cs.w;
				if (ground * 10.0 < cameraNearFar.y * 0.99)
					absorb = 1.0 - exp(-thickness * 0.4);
				else
					absorb = max(alpha, 0.85);
				absorb = max(absorb, 0.18);

				// shoreline foam: along the shore (baked per vertex),
				// broken up and drifting with the waves
				if (vShore > 0.01) {
					vec2 fp = P.xz / 10.0;
					float tt = animationTimer * 40.0;
					float n1 = vnoise(fp * 2.3 + vec2(tt * 0.13, tt * 0.07));
					float n2 = vnoise(fp * 7.1 - vec2(tt * 0.21, -tt * 0.11));
					float edge = smoothstep(0.0, 0.6, vShore);
					// lines of foam that lap towards the shore
					float lap = 0.5 + 0.5 * sin(vShore * 12.0 - tt * 1.5 + n1 * 4.0);
					foam = smoothstep(0.45, 0.75, edge * (0.55 + 0.45 * lap) + 0.3 * (n1 * 0.6 + n2 * 0.4) - 0.1) * edge;
					foam *= 0.85 * clamp(1.0 - dist / 600.0, 0.0, 1.0);
					absorb = max(absorb, foam);
				}
#endif
			}
#endif
			// sun / moon glint (energy concentrated in a tight lobe -> bloom)
			float rl = max(dot(R, sunDirection.xyz), 0.0);
			// slightly wider lobe than a perfect mirror so the glint forms a
			// coherent streak instead of single-pixel sparkles
			float spec = pow(rl, 1200.0) * 40.0 + pow(rl, 200.0) * 0.5;
			vec3 glintColor = max(dayLight, vec3(0.25, 0.3, 0.4)) * vec3(1.0, 0.95, 0.85);
			vec3 glint = glintColor * spec * sunDirection.w * sunVisibility;

			// deep water body is darker and less saturated than the texture
			float bodyLum = dot(body, vec3(0.2126, 0.7152, 0.0722));
			body = mix(vec3(bodyLum), body, 0.65) * vec3(0.26, 0.4, 0.48);
			if (foam > 0.0) {
				// white, lit like the water surface (from what lighting did
				// to the water texture)
				float lit = dot(col.rgb, vec3(0.2126, 0.7152, 0.0722)) /
					max(dot(base.rgb, vec3(0.2126, 0.7152, 0.0722)), 0.05);
				body = mix(body, vec3(0.92, 0.95, 0.97) * lit, foam);
			}

			// Compose for alpha blending:
			// out = F*refl + (1-F)*(absorb*body + (1-absorb)*background)
			float outAlpha = 1.0 - (1.0 - fresnel) * (1.0 - absorb);
			vec3 outColor = fresnel * reflection + (1.0 - fresnel) * absorb * body;
			col.rgb = outColor / max(outAlpha, 1e-3) + glint / max(outAlpha, 0.2);
			alpha = outAlpha;
#ifdef WATER_TRANSLUCENT
			if (refractParams.z > 0.5 && outAlpha < 0.999) {
				// Refraction: what is under the water, seen through the
				// rippled surface. The offset grows with the ripples and
				// the water depth and shrinks with distance.
				vec2 suv = gl_FragCoord.xy * refractParams.xy;
				vec3 dN = N - Nflat;
				float depthK = clamp(waterThick * 0.35, 0.15, 1.0);
				float distK = 1.0 / (1.0 + dist / 150.0);
				vec2 off = vec2(dN.x, -dN.z) * 1.6 * depthK * distK;
				// stay away from the screen borders
				off *= smoothstep(0.0, 0.05, min(min(suv.x, suv.y), min(1.0 - suv.x, 1.0 - suv.y)));
				vec2 ruv = clamp(suv + off, vec2(0.001), vec2(0.999));
#ifdef ENABLE_SSR
				// don't pick up things in front of the water (an object
				// that stands in the water): keep the straight view there
				if (behindDepth > 0.0) {
					float dR = captureDepth(captureUVHere + (ruv - suv));
					if (dR < behindDepth)
						ruv = suv;
				}
#endif
				vec3 background = texture2D(refractTexture, ruv).rgb;
				col.rgb = outColor + (1.0 - outAlpha) * background + glint;
				alpha = 1.0;
			}
#endif
		}
	}
#endif

#if defined(UNDERWATER_POST) && (MATERIAL_TYPE == TILE_MATERIAL_LIQUID_TRANSPARENT || MATERIAL_TYPE == TILE_MATERIAL_WAVING_LIQUID_TRANSPARENT)
	// The surface seen from under water: the underwater pass draws what it
	// looks like (the world above through Snell's window, the mirroring
	// underside around it), so the texture only leaves a faint trace
	if (underwaterColor.a > 0.5) {
		vec3 Vu = normalize(worldPosition + cameraOffset - cameraPosition);
		vec3 Nu = length(vNormal) > 1e-3 ? normalize(vNormal) : vec3(0.0, 1.0, 0.0);
		if (dot(Vu, Nu) > 0.0 && Nu.y > 0.2)
			alpha *= 0.12;
	}
#endif

#if defined(ENABLE_WEATHER_SURFACES) && MATERIAL_TYPE != TILE_MATERIAL_LIQUID_TRANSPARENT && MATERIAL_TYPE != TILE_MATERIAL_LIQUID_OPAQUE && MATERIAL_TYPE != TILE_MATERIAL_WAVING_LIQUID_TRANSPARENT && MATERIAL_TYPE != TILE_MATERIAL_WAVING_LIQUID_OPAQUE && MATERIAL_TYPE != TILE_MATERIAL_WAVING_LIQUID_BASIC
	// Weather on surfaces: wet, puddles, snow (only under the open sky)
	if (vRainExposure > 0.01 && weatherParams.x + weatherParams.y + weatherParams.z > 0.0) {
		vec3 Pn = (worldPosition + cameraOffset) / 10.0;
		bool hasN = dot(vNormal, vNormal) > 1e-4;
		vec3 Nw = hasN ? normalize(vNormal) : vec3(0.0, 1.0, 0.0);
		float up = Nw.y;
		float baseLum = max(dot(base.rgb, vec3(0.2126, 0.7152, 0.0722)), 0.04);
		// light arriving here (grey), from what lighting did to the texture
		float lightHere = dot(col.rgb, vec3(0.2126, 0.7152, 0.0722)) / baseLum;
		vec3 V = normalize(cameraPosition - (worldPosition + cameraOffset));

		// snow: settles on upward faces, thin and patchy at first
		float snowN = wxNoise(Pn.xz * 1.7) * 0.6 + wxNoise(Pn.xz * 6.0) * 0.4;
		float snowAmt = weatherParams.z * vRainExposure * smoothstep(0.2, 0.7, up);
		float snow = smoothstep(0.35, 0.6, snowAmt + (snowN - 0.5) * 0.5 * (1.0 - snowAmt));
		// sparkle and slight blue in the shade
		vec3 snowCol = vec3(0.93, 0.95, 1.0) * (0.9 + 0.1 * wxNoise(Pn.xz * 24.0));
		col.rgb = mix(col.rgb, snowCol * lightHere, snow);

		// wet: porous surfaces darken, everything gets a glossy sheen
		float wet = weatherParams.x * vRainExposure * mix(0.5, 1.0, max(up, 0.0)) * (1.0 - snow);
		float porosity = 1.0 - 0.5 * baseLum;
		col.rgb *= 1.0 - 0.38 * wet * porosity;

		// puddles: flat tops, in the low spots of a patchy noise pattern
		float pn = wxNoise(Pn.xz * 0.45) * 0.65 + wxNoise(Pn.xz * 1.9) * 0.35;
		float puddle = weatherParams.y * vRainExposure * smoothstep(0.92, 0.99, up) * (1.0 - snow) *
			smoothstep(0.62, 0.52, pn + 0.35 * (1.0 - weatherParams.y));
		vec3 Np = Nw;
		if (puddle > 0.0 && weatherParams.w > 0.0) {
			vec2 rip = rainRipples(Pn.xz * 2.5, animationTimer * 60.0) * weatherParams.w;
			Np = normalize(Nw + vec3(rip.x, 0.0, rip.y) * 0.08);
		}
		float gloss = max(wet * 0.6, puddle);
		if (gloss > 0.0) {
			vec3 R = reflect(-V, Np);
			float cosT = clamp(dot(V, Np), 0.0, 1.0);
			float fres = 0.02 + 0.98 * pow(1.0 - cosT, 5.0);
			vec3 sky = mix(fogColor.rgb, skyZenithColor, pow(clamp(R.y, 0.0, 1.0), 0.5));
			// the sky reflection is dimmer where little sky light arrives
			sky *= clamp(lightHere * 0.8, 0.0, 1.2);
			// puddles: dark water over the ground, mirror at grazing angles
			col.rgb = mix(col.rgb, col.rgb * 0.55, puddle);
			col.rgb = mix(col.rgb, sky, fres * gloss);
			// sun glint on the wet film
			float sp = pow(max(dot(R, sunDirection.xyz), 0.0), mix(60.0, 400.0, puddle));
			col.rgb += dayLight * sp * gloss * sunVisibility * sunDirection.w * 2.0 * (1.0 - nightRatio);
		}
	}
	// lightning lights everything under the open sky for an instant
	if (lightningFlash > 0.0)
		col.rgb += base.rgb * vec3(0.75, 0.8, 1.0) * lightningFlash * 1.5 *
			max(vRainExposure, 0.3 * smoothstep(0.3, 0.8, 1.0 - nightRatio + 0.5));
#endif

	bool camUnderwater = false;
#ifdef ENABLE_UNDERWATER_EFFECTS
	// Under water: light is absorbed (red first, then green) and scattered
	// by the water, with shafts of sunlight coming down through the waves
	if (underwaterColor.a > 0.5) {
		camUnderwater = true;
#ifndef UNDERWATER_POST
		vec3 camP = cameraPosition / 10.0;
		vec3 toP = (worldPosition + cameraOffset) / 10.0 - camP;
		float d = length(toP);
		// only the part of the view ray below the water surface (a - 1 =
		// how far the surface is above the camera)
		vec3 dirP = toP / max(d, 1e-3);
		if (dirP.y > 1e-3)
			d = min(d, (underwaterColor.a - 1.0) / dirP.y);
		vec3 trans = exp(-vec3(0.32, 0.10, 0.065) * d);
		vec3 L = length(sunDirection.xyz) > 1e-3 ? normalize(sunDirection.xyz) : vec3(0.0, 1.0, 0.0);
		// refracted at the surface (n = 1.33): steeper under water
		vec2 Lh = L.xz / 1.33;
		L = vec3(Lh.x, sqrt(max(1.0 - dot(Lh, Lh), 0.0)), Lh.y);
		float shaft = 0.0;
		for (int i = 0; i < 4; i++) {
			vec3 q = camP + toP * min((float(i) + 0.5) / 4.0, 12.0 / max(d, 1e-3));
			// project along the light onto a horizontal plane: shafts are
			// lines along the light direction
			vec2 s = q.xz - L.xz / L.y * q.y;
			shaft += uwNoise(s * 0.35 + vec2(animationTimer * 9.0, animationTimer * 5.0)) *
				uwNoise(s * 0.9 - vec2(animationTimer * 6.0, 0.0));
		}
		shaft = smoothstep(0.15, 0.6, shaft / 4.0) * sunDirection.w;
		vec3 inscatter = underwaterColor.rgb * (1.0 + 0.9 * shaft);
		col.rgb = col.rgb * trans + inscatter * (1.0 - trans);
#endif
	}
#endif

#ifdef ENABLE_NATURAL_LIGHTING
	// Aerial perspective: distant blocks fade into the same sky the clouds
	// and the sky dome show (before the classic fog takes over at the end
	// of the view range)
	if (!camUnderwater) {
		vec3 viewDir = normalize(worldPosition + cameraOffset - cameraPosition);
		float distN = length(eyeVec) / 10.0;
		float k = (0.35 + 1.4 * atmosphereHaze) / max(fogDistance / 10.0, 60.0);
		float haze = (1.0 - exp(-distN * k)) * 0.55;
		col.rgb = mix(col.rgb, atmosphereColor(viewDir), haze);
	}
#endif

	// Due to a bug in some (older ?) graphics stacks (possibly in the glsl compiler ?),
	// the fog will only be rendered correctly if the last operation before the
	// clamp() is an addition. Else, the clamp() seems to be ignored.
	// E.g. the following won't work:
	//      float clarity = clamp(fogShadingParameter
	//		* (fogDistance - length(eyeVec)) / fogDistance), 0.0, 1.0);
	// As additions usually come for free following a multiplication, the new formula
	// should be more efficient as well.
	// Note: clarity = (1 - fogginess)
	float clarity = clamp(fogShadingParameter
		- fogShadingParameter * length(eyeVec) / fogDistance, 0.0, 1.0);
	float fogColorMax = max(max(fogColor.r, fogColor.g), fogColor.b);
	// Prevent zero division.
	if (fogColorMax < 0.0000001) fogColorMax = 1.0;
	// For high clarity (light fog) we tint the fog color.
	// For this to not make the fog color artificially dark we need to normalize using the
	// fog color's brightest value. We then blend our base color with this to make the fog.
	col = mix(fogColor * pow(fogColor / fogColorMax, vec4(2.0 * clarity)), col, clarity);
	col = vec4(col.rgb, alpha);

	gl_FragColor = col;
}
