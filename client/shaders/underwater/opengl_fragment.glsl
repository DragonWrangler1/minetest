// The water between the camera and everything on screen, when the camera is
// under water. Full resolution, drawn onto the scene in two blended passes:
//   UW_SCATTER == 0: transmittance, multiplied onto the scene
//   UW_SCATTER == 1: light scattered by the water and the sun shafts, added
// (a single pass can't do per-channel absorption with ordinary blending)

#if defined(GL_ES) && defined(GL_FRAGMENT_PRECISION_HIGH)
precision highp float;
#endif

#define depthmap texture0
#define noiseAtlas texture1

uniform sampler2D depthmap;
uniform sampler2D noiseAtlas;

uniform mat4 cloudInvViewProj;  // NDC -> camera-relative world (BS units)
uniform vec4 uwColor;           // lit water colour (gamma), 1 + distance up to the surface
uniform vec4 uwLight;           // refracted light direction (up), shaft strength
uniform vec4 uwCamera;          // camera x, y, z (x, z mod 64 nodes), time (s)

CENTROID_ VARYING_ mediump vec2 varTexCoord;

const float BS = 10.0;
// a ray that hits nothing: deep water all the way
const float FAR = 200.0;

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

// Absorption per node, from the colour of the water: clear blue water takes
// the reds first and lets blue through far, murky water absorbs everything
// faster.
vec3 absorption()
{
	vec3 c = uwColor.rgb / max(max(uwColor.r, max(uwColor.g, uwColor.b)), 1e-4);
	return 0.03 + 0.22 * (1.0 - c);
}

#if UW_SCATTER
float hg(float cosT, float g)
{
	float g2 = g * g;
	return (1.0 - g2) / pow(1.0 + g2 - 2.0 * g * cosT, 1.5);
}

// Where the waves focus the sunlight: bright spots (Worley cells) that
// wander with the waves, grouped into brighter and darker patches. Seen
// from the side, each spot becomes a beam. Deeper down they spread out
// and soften.
float caustic(vec2 s, float below, float time)
{
	vec4 a = noise3(vec3(s / 24.0, fract(time * 0.013)));
	vec4 b = noise3(vec3(s / 9.0 + vec2(0.37, 0.11), fract(time * 0.031 + 0.5)));
	float soft = clamp(below / 24.0, 0.0, 1.0);
	float spot = smoothstep(0.62 - 0.2 * soft, 0.92 - 0.1 * soft, b.g);
	return spot * smoothstep(0.25, 0.7, a.r) * 2.2;
}
#endif

void main(void)
{
	vec2 uv = varTexCoord.st;
	float depth = texture2D(depthmap, uv).r;

	vec2 ndc = uv * 2.0 - 1.0;
	vec4 farp = cloudInvViewProj * vec4(ndc, 1.0, 1.0);
	vec3 dir = normalize(farp.xyz / farp.w);
	float tScene = FAR;
	if (depth < 1.0) {
		vec4 pp = cloudInvViewProj * vec4(ndc, depth * 2.0 - 1.0, 1.0);
		tScene = min(length(pp.xyz / pp.w) / BS, FAR);
	}

	// How much the view is fogged. Rays that reach the surface show the
	// world above at every angle (no Snell's window cut-off): the water up
	// to the surface fogs it, and so does a part of the way beyond, so the
	// world above shows near by and fades away with distance. Low angles
	// cross a lot of water and are hidden the most.
	float surf = uwColor.a - 1.0;
	float d = tScene;      // fog distance (nodes of water)
	float dWater = tScene; // the part that really is water (for the shafts)
	if (dir.y > 1e-3) {
		float tSurf = surf / dir.y;
		if (tScene > tSurf) {
			float tAir = tScene - tSurf;
			dWater = tSurf;
			// (capped: the sky and far hills still show, dimly)
			d = tSurf + min(0.25 * tAir, 10.0);
		}
	}
	vec3 k = absorption();
	vec3 trans = exp(-k * d);

#if !UW_SCATTER
	gl_FragColor = vec4(trans, 1.0);
#else
	// light scattered towards the camera: bright towards the surface,
	// darker looking down into the depth
	float up = dir.y * 0.5 + 0.5;
	vec3 water = uwColor.rgb * mix(0.5, 1.35, up * up);
	vec3 col = water * (1.0 - trans);

	// Sun shafts: march the first stretch of the ray; at each point follow
	// the refracted light up to the surface to see whether the waves focus
	// light there. Each pixel integrates across the pattern, so it appears
	// as beams along the light direction.
	if (uwLight.w > 0.0) {
		vec3 L = uwLight.xyz;
		float cosT = dot(dir, L);
		// forward scattering: beams glow when looking towards the light
		// (not too much: the bright surface is right there)
		float ph = hg(cosT, 0.45) * 0.15 + 0.1;
		const int STEPS = 16;
		float tMax = min(dWater, 32.0);
		float stepLen = tMax / float(STEPS);
		// interleaved gradient noise against banding
		float jitter = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
		float kAvg = dot(k, vec3(0.3, 0.4, 0.3));
		vec2 slope = L.xz / max(L.y, 0.2);
		float acc = 0.0;
		for (int i = 0; i < STEPS; i++) {
			float t = (float(i) + jitter) * stepLen;
			vec3 p = dir * t;
			float below = surf - p.y;
			if (below < 0.0)
				continue;
			vec2 s = uwCamera.xz + p.xz + slope * below;
			// beams form a little below the surface, and the ones right
			// next to the camera would only be huge blurry smears
			float fade = smoothstep(0.3, 2.5, below) * smoothstep(1.0, 5.0, t);
			acc += caustic(s, below, uwCamera.w) * fade * exp(-below * 0.09 - kAvg * t);
		}
		acc *= stepLen;
		float lum = max(dot(uwColor.rgb, vec3(0.2126, 0.7152, 0.0722)), 0.02);
		vec3 shaftCol = mix(uwColor.rgb, vec3(lum), 0.35) * 1.6 + 0.04;
		col += shaftCol * acc * ph * uwLight.w * 0.9;
	}

	gl_FragColor = vec4(col, 1.0);
#endif
}
