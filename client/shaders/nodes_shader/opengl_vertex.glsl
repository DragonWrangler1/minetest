uniform mat4 mWorld;
// Color of the light emitted by the sun.
uniform vec3 dayLight;

// The cameraOffset is the current center of the visible world.
uniform highp vec3 cameraOffset;
uniform float animationTimer;

VARYING_ vec3 vNormal;
// World position in the visible world (i.e. relative to the cameraOffset.)
// This can be used for many shader effects without loss of precision.
// If the absolute position is required it can be calculated with
// cameraOffset + worldPosition (for large coordinates the limits of float
// precision must be considered).
VARYING_ vec3 worldPosition;
// The centroid keyword ensures that after interpolation the texture coordinates
// lie within the same bounds when MSAA is en- or disabled.
// This fixes the stripes problem with nearest-neighbor textures and MSAA.
CENTROID_ VARYING_ lowp vec4 varColor;
CENTROID_ VARYING_ mediump vec2 varTexCoord;
// Conditional because 'flat' is not available on old GLSL
#ifdef USE_ARRAY_TEXTURE
flat VARYING_ uint varTexLayer;
#endif
CENTROID_ VARYING_ float nightRatio;

#ifdef ENABLE_DYNAMIC_SHADOWS
	// shadow uniforms
	uniform vec3 v_LightDirection;
	uniform float f_textureresolution;
	uniform mat4 m_ShadowViewProj;
	uniform float f_shadowfar;
	uniform float f_shadow_strength;
	uniform float f_timeofday;
	uniform vec4 CameraPos;

	VARYING_ float cosLight;
	VARYING_ float normalOffsetScale;
	VARYING_ float adj_shadow_strength;
	VARYING_ float f_normal_length;
	VARYING_ vec3 shadow_position;
	VARYING_ float perspective_factor;
#endif

VARYING_ highp vec3 eyeVec;
// Color of the light emitted by the light sources.
const vec3 artificialLight = vec3(1.04, 1.04, 1.04);

#if defined(ENABLE_COLORED_LIGHTS) || defined(ENABLE_WATER_CAUSTICS) || defined(ENABLE_WEATHER_SURFACES) || (defined(ENABLE_WATER_REFLECTIONS) && MATERIAL_WATER_REFLECTIONS)
// Per-vertex data baked into the mesh (see bakeVertexExtras in
// mapblock_mesh.cpp), packed into the length of the vertex normal:
// |n| = 1 + code / 2^19, code = 1 + (depth << 15 | r << 10 | g << 5 | b).
// Returns the light hue in `tint` (rgb, brightest channel 1; a = 1 if
// tinted) and the water depth above the vertex in nodes (0 = not under water).
void decodeVertexExtras(vec3 n, out vec4 tint, out float waterDepth)
{
	tint = vec4(1.0, 1.0, 1.0, 0.0);
	waterDepth = 0.0;
	float code = floor((length(n) - 1.0) * 524288.0 + 0.5) - 1.0;
	if (code < 0.0 || code >= 262144.0)
		return;
	waterDepth = floor(code / 32768.0);
	code -= waterDepth * 32768.0;
	float r = floor(code / 1024.0);
	float g = floor((code - r * 1024.0) / 32.0);
	float b = code - r * 1024.0 - g * 32.0;
	if (code > 0.0)
		tint = vec4(vec3(r, g, b) / 31.0, 1.0);
}
#endif

#if defined(ENABLE_WATER_REFLECTIONS) && MATERIAL_WATER_REFLECTIONS
// Water surface: how much shore is around (0..1), for the foam
VARYING_ float vShore;
#endif

#ifdef ENABLE_WATER_CAUSTICS
// Caustics strength (0 = none) and water depth (nodes) for the fragment shader
VARYING_ float vCaustics;
VARYING_ float vWaterDepth;
#endif

// Normalize so the brightest channel equals `peak` (keeps intensity, changes hue)
vec3 normalizePeak(vec3 c, float peak)
{
	return c * (peak / max(max(c.r, c.g), max(c.b, 1e-3)));
}

// Concept: hue of the artificial (non-sun) light at this vertex.
// `level` is the baked artificial light brightness (0..1).
// `sunMask` (0..1) says how much the artificial light competes with daylight:
// a lamp under the noon sun should barely tint, a lamp in a cave fully.
vec3 getArtificialLight(vec4 tint, float level, float sunMask)
{
	vec3 light = artificialLight;
#ifdef ENABLE_COLORED_LIGHTS
	// faces of a light source: even, neutral light (see bakeLightTint)
	if (tint.a > 0.0 && min(tint.r, min(tint.g, tint.b)) > 0.995)
		return artificialLight;
#endif
#ifdef ENABLE_WARM_LIGHTING
	// Black-body style falloff: bright near the source = warm white,
	// fading edges = deep amber, like real fire light.
	vec3 ember = vec3(1.0, 0.64, 0.40);
	vec3 warmWhite = vec3(1.0, 0.93, 0.85);
	vec3 warm = normalizePeak(mix(ember, warmWhite, smoothstep(0.05, 0.85, level)), 1.04);
	light = mix(warm, light, sunMask * 0.8);
#endif
#ifdef ENABLE_COLORED_LIGHTS
	if (tint.a > 0.0) {
		vec3 hue = tint.rgb;
		float hl = dot(hue, vec3(0.2126, 0.7152, 0.0722));
		// emitted light looks much paler than the glowing texture: keep
		// only about half of the hue's saturation
		hue = normalizePeak(max(mix(vec3(hl), hue, 0.55), 0.0), 1.04);
		// The light's own hue replaces the generic firelight colour (it is
		// not multiplied by it, which pushed every lamp towards orange);
		// keep a little of the base so mixed lights don't look flat.
		float amount = 0.85 * (1.0 - 0.8 * sunMask);
		light = mix(light, hue * 1.1, amount);
		light = normalizePeak(light, 1.04);
	}
#endif
	return light;
}

#ifdef ENABLE_WARM_LIGHTING
// Moon strength 0..1 (altitude, 0 when hidden), set by the client.
uniform float moonLight;
// How much of this vertex's light is moonlight (0 = day or artificial light).
VARYING_ float vMoonlight;

// 0 at day, 1 at night; follows the smooth day/night ratio.
float getNightFactor(vec3 day)
{
	return 1.0 - smoothstep(0.18, 0.5, dot(day, vec3(0.2126, 0.7152, 0.0722)));
}

// Fraction of the light that is moonlight (drives scotopic desaturation),
// so lamp-lit surfaces outdoors keep their full color.
float getMoonlightShare(vec3 sky, vec3 lamp, vec3 day)
{
	const vec3 lw = vec3(0.2126, 0.7152, 0.0722);
	float s = dot(sky, lw);
	return getNightFactor(day) * s / max(s + dot(lamp, lw), 1e-4);
}

// Concept: night sky light is a cool moonlit blue instead of grey/black,
// so warm torches pop. `day` is the dayLight uniform (sunlight color).
vec3 getSkyLight(vec3 day)
{
	// Starlight floor when the moon is down, full moonlight when it is high.
	// The levels compensate for the tone-mapping toe, which crushes darks.
	float moonPeak = mix(0.13, 0.32, moonLight);
	vec3 moon = normalizePeak(vec3(0.68, 0.78, 1.0),
		max(moonPeak, max(day.r, max(day.g, day.b))));
	// Day -> night blend; moon is never dimmer than the dayLight it replaces,
	// so dusk fades into moonlight without popping.
	return mix(day, moon, getNightFactor(day));
}
#else
#define getSkyLight(day) (day)
#endif

#ifdef ENABLE_WEATHER_SURFACES
// How much rain/snow falls on this vertex: full daylight level (open sky)
VARYING_ float vRainExposure;
#endif

#ifdef ENABLE_NATURAL_LIGHTING
// Voxel sky light level at this vertex (0..1, after the soft remap below),
// without the baked face shading.
VARYING_ float vSkyLevel;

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

// Voxel sunlight loses one level per node, so overhangs and cave mouths
// darken abruptly. Real sky light bounces: lift the middle levels, keep
// full sunlight (and the smooth-lighting corner shading near it) and deep
// darkness unchanged.
float softSkyLight(float l)
{
	float d = 1.0 - l;
	return l + 1.25 * l * d * d;
}
#endif

#ifdef ENABLE_DYNAMIC_SHADOWS

uniform float xyPerspectiveBias0;
uniform float xyPerspectiveBias1;
uniform float zPerspectiveBias;

vec4 getRelativePosition(in vec4 position)
{
	vec2 l = position.xy - CameraPos.xy;
	vec2 s = l / abs(l);
	s = (1.0 - s * CameraPos.xy);
	l /= s;
	return vec4(l, s);
}

float getPerspectiveFactor(in vec4 relativePosition)
{
	float pDistance = length(relativePosition.xy);
	float pFactor = pDistance * xyPerspectiveBias0 + xyPerspectiveBias1;
	return pFactor;
}

vec4 applyPerspectiveDistortion(in vec4 position)
{
	vec4 l = getRelativePosition(position);
	float pFactor = getPerspectiveFactor(l);
	l.xy /= pFactor;
	position.xy = l.xy * l.zw + CameraPos.xy;
	position.z *= zPerspectiveBias;
	return position;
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
#endif


float smoothCurve(float x)
{
	return x * x * (3.0 - 2.0 * x);
}


float triangleWave(float x)
{
	return abs(fract(x + 0.5) * 2.0 - 1.0);
}


float smoothTriangleWave(float x)
{
	return smoothCurve(triangleWave(x)) * 2.0 - 1.0;
}

#if MATERIAL_WAVING_LIQUID && ENABLE_WAVING_WATER

//
// Simple, fast noise function.
// See: https://gist.github.com/patriciogonzalezvivo/670c22f3966e662d2f83
//
vec4 perm(vec4 x)
{
	return mod(((x * 34.0) + 1.0) * x, 289.0);
}

float snoise(vec3 p)
{
	vec3 a = floor(p);
	vec3 d = p - a;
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

	return o4.y * d.y + o4.x * (1.0 - d.y);
}

#endif




void main(void)
{
#ifdef USE_ARRAY_TEXTURE
	varTexLayer = inVertexAux;
#endif
	varTexCoord = inTexCoord0.st;

	vec4 wpos = mWorld * inVertexPosition;
// OpenGL < 4.3 does not support continued preprocessor lines
#if (MATERIAL_TYPE == TILE_MATERIAL_WAVING_LEAVES && ENABLE_WAVING_LEAVES) || (MATERIAL_TYPE == TILE_MATERIAL_WAVING_PLANTS && ENABLE_WAVING_PLANTS)
	float disp_x;
	float disp_z;

	float tOffset = (wpos.x + wpos.y) * 0.001 + wpos.z * 0.002;
	disp_x = (smoothTriangleWave(animationTimer * 23.0 + tOffset) +
		smoothTriangleWave(animationTimer * 11.0 + tOffset)) * 0.4;
	disp_z = (smoothTriangleWave(animationTimer * 31.0 + tOffset) +
		smoothTriangleWave(animationTimer * 29.0 + tOffset) +
		smoothTriangleWave(animationTimer * 13.0 + tOffset)) * 0.5;
#endif

	vec4 pos = inVertexPosition;
#if MATERIAL_WAVING_LIQUID && ENABLE_WAVING_WATER
	// Generate waves with Perlin-type noise.
	// The constants are calibrated such that they roughly
	// correspond to the old sine waves.
	vec3 wavePos = wpos.xyz + cameraOffset;
	// The waves are slightly compressed along the z-axis to get
	// wave-fronts along the x-axis.
	wavePos.x /= WATER_WAVE_LENGTH * 3.0;
	wavePos.z /= WATER_WAVE_LENGTH * 2.0;
	wavePos.z += animationTimer * WATER_WAVE_SPEED * 10.0;
	pos.y += (snoise(wavePos) - 1.0) * WATER_WAVE_HEIGHT * 5.0;
#elif MATERIAL_TYPE == TILE_MATERIAL_WAVING_LEAVES && ENABLE_WAVING_LEAVES
	pos.x += disp_x;
	pos.y += disp_z * 0.1;
	pos.z += disp_z;
#elif MATERIAL_TYPE == TILE_MATERIAL_WAVING_PLANTS && ENABLE_WAVING_PLANTS
	// bottom of plant doesn't wave
	if (varTexCoord.y < 0.05) {
		pos.x += disp_x;
		pos.z += disp_z;
	}
#endif
#if MATERIAL_TYPE == TILE_MATERIAL_WAVING_LEAVES || MATERIAL_TYPE == TILE_MATERIAL_WAVING_PLANTS
	// Prevent z-fighting of oversized plants
	pos.z += fract(wpos.y * 0.1) * 0.1;
#endif

	worldPosition = (mWorld * pos).xyz;
	gl_Position = mWorldViewProj * pos;

	eyeVec = -(mWorldView * pos).xyz;
	vec3 vertexNormal = inVertexNormal;
	vec4 lightTint = vec4(1.0, 1.0, 1.0, 0.0);
	float waterDepth = 0.0;
#if defined(ENABLE_COLORED_LIGHTS) || defined(ENABLE_WATER_CAUSTICS) || defined(ENABLE_WEATHER_SURFACES) || (defined(ENABLE_WATER_REFLECTIONS) && MATERIAL_WATER_REFLECTIONS)
	decodeVertexExtras(vertexNormal, lightTint, waterDepth);
	// the packed data made the normal longer, restore unit length
	if (dot(vertexNormal, vertexNormal) > 1e-6)
		vertexNormal = normalize(vertexNormal);
#endif
#ifndef ENABLE_COLORED_LIGHTS
	lightTint = vec4(1.0, 1.0, 1.0, 0.0);
#endif
#if defined(ENABLE_WATER_REFLECTIONS) && MATERIAL_WATER_REFLECTIONS
	// on water surfaces the depth field holds the shore amount (0..7)
	vShore = waterDepth / 7.0;
	waterDepth = 0.0;
#endif
#ifdef ENABLE_WATER_CAUSTICS
	vWaterDepth = waterDepth;
	// only where daylight gets in (voxel sunlight), by day
	vCaustics = waterDepth > 0.0 ?
		smoothstep(0.0, 0.25, inVertexColor.a) *
		smoothstep(0.25, 0.6, dot(dayLight.rgb, vec3(0.2126, 0.7152, 0.0722))) : 0.0;
#endif
#ifdef SECONDSTAGE
	normalPass = normalize((vertexNormal+1)/2);
#endif
	vNormal = vertexNormal;

	// Calculate color.
	vec4 color = inVertexColor;
	// Red, green and blue components are pre-multiplied with
	// the brightness, so now we have to multiply these
	// colors with the color of the incoming light.
	// The pre-baked colors are halved to prevent overflow.
	// The alpha gives the ratio of sunlight in the incoming light.
	nightRatio = 1.0 - color.a;
#ifdef ENABLE_WEATHER_SURFACES
	{
		// light level 15 from the sky bank only under the open sky; side
		// faces are baked darker, so compare them against their shade
		float lvl = max(color.r, max(color.g, color.b)) * 2.0;
		float faceShade = abs(inVertexNormal.y) > 0.5 * length(inVertexNormal) ?
			(inVertexNormal.y > 0.0 ? 1.0 : 0.5) : 0.8;
		vRainExposure = smoothstep(0.86, 0.97, lvl / faceShade) * smoothstep(0.4, 0.9, color.a);
		// not under water (sky light shines through it, rain doesn't)
		if (waterDepth > 0.0)
			vRainExposure = 0.0;
	}
#endif
#ifdef ENABLE_NATURAL_LIGHTING
	{
		float shade = bakedFaceShade(inVertexNormal);
		float level = clamp(max(color.r, max(color.g, color.b)) * 2.0 / shade, 0.0, 1.0);
		float soft = softSkyLight(level);
		// only the sunlight share is remapped, lamp light keeps its falloff
		color.rgb *= mix(1.0, soft / max(level, 1e-3), color.a);
		vSkyLevel = mix(level, soft, color.a) * color.a;
	}
#endif
	float artificialLevel = max(color.r, max(color.g, color.b)) * 2.0;
	// color.a > 0 means the sunlight bank reaches this vertex (outdoors)
	float sunMask = smoothstep(0.0, 0.08, color.a) *
		smoothstep(0.3, 0.9, dot(dayLight.rgb, vec3(0.2126, 0.7152, 0.0722)));
	vec3 skyLight = color.a * getSkyLight(dayLight.rgb);
#ifdef ENABLE_WARM_LIGHTING
	// Eye adaptation: near lamps the dim moonlight fades, so lamp light stays
	// warm and colorful instead of being washed out by the blue.
	skyLight *= 1.0 - 0.7 * smoothstep(0.0, 0.6, nightRatio) * getNightFactor(dayLight.rgb);
#endif
	vec3 lampLight = nightRatio * getArtificialLight(lightTint, artificialLevel, sunMask);
	color.rgb = color.rgb * (skyLight + lampLight) * 2.0;
#ifdef ENABLE_WARM_LIGHTING
	vMoonlight = getMoonlightShare(skyLight, lampLight, dayLight.rgb);
#endif
	color.a = 1.0;

	// Emphase blue a bit in darker places
	// See C++ implementation in mapblock_mesh.cpp final_color_blend()
	float brightness = (color.r + color.g + color.b) / 3.0;
	color.b += max(0.0, 0.021 - abs(0.2 * brightness - 0.021) +
		0.07 * brightness);

	varColor = clamp(color, 0.0, 1.0);

#ifdef ENABLE_DYNAMIC_SHADOWS
	if (f_shadow_strength > 0.0) {
#if MATERIAL_TYPE == TILE_MATERIAL_WAVING_PLANTS && ENABLE_WAVING_PLANTS
		// The shadow shaders don't apply waving when creating the shadow-map.
		// We are using the not waved inVertexPosition to avoid ugly self-shadowing.
		vec4 shadow_pos = inVertexPosition;
#else
		vec4 shadow_pos = pos;
#endif
		vec3 nNormal;
		f_normal_length = length(vNormal);

		/* normalOffsetScale is in world coordinates (1/10th of a meter)
		   z_bias is in light space coordinates */
		float normalOffsetScale, z_bias;
		float pFactor = getPerspectiveFactor(getRelativePosition(m_ShadowViewProj * mWorld * shadow_pos));
		if (f_normal_length > 0.0) {
			nNormal = normalize(vNormal);
			cosLight = max(1e-5, dot(nNormal, -v_LightDirection));
			float sinLight = pow(1.0 - pow(cosLight, 2.0), 0.5);
			normalOffsetScale = 2.0 * pFactor * pFactor * sinLight * min(f_shadowfar, 500.0) /
					xyPerspectiveBias1 / f_textureresolution;
			z_bias = 1.0 * sinLight / cosLight;
		}
		else {
			nNormal = vec3(0.0);
			cosLight = clamp(dot(v_LightDirection, normalize(vec3(v_LightDirection.x, 0.0, v_LightDirection.z))), 1e-2, 1.0);
			float sinLight = pow(1.0 - pow(cosLight, 2.0), 0.5);
			normalOffsetScale = 0.0;
			z_bias = 3.6e3 * sinLight / cosLight;
		}
		z_bias *= pFactor * pFactor / f_textureresolution / f_shadowfar;

		shadow_position = applyPerspectiveDistortion(m_ShadowViewProj * mWorld * (shadow_pos + vec4(normalOffsetScale * nNormal, 0.0))).xyz;
#if !defined(ENABLE_TRANSLUCENT_FOLIAGE) || MATERIAL_TYPE != TILE_MATERIAL_WAVING_LEAVES
		shadow_position.z -= z_bias;
#endif
		perspective_factor = pFactor;

		if (f_timeofday < 0.2) {
			adj_shadow_strength = f_shadow_strength * 0.5 *
				(1.0 - mtsmoothstep(0.18, 0.2, f_timeofday));
		} else if (f_timeofday >= 0.8) {
			adj_shadow_strength = f_shadow_strength * 0.5 *
				mtsmoothstep(0.8, 0.83, f_timeofday);
		} else {
			adj_shadow_strength = f_shadow_strength *
				mtsmoothstep(0.20, 0.25, f_timeofday) *
				(1.0 - mtsmoothstep(0.7, 0.8, f_timeofday));
		}
	}
#endif
}
