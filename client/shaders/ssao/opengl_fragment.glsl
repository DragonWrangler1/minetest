// Half resolution screen-space ambient occlusion.
// Output: r = ambient visibility (1 = unoccluded).
#define depthmap texture0

uniform sampler2D depthmap;
uniform vec2 cameraNearFar;
// projection matrix [0][0] and [1][1]
uniform vec2 projScale;
uniform float ssaoStrength;
uniform vec2 texelSize0;

CENTROID_ VARYING_ mediump vec2 varTexCoord;

float linearDepth(float z)
{
	float n = cameraNearFar.x;
	float f = cameraNearFar.y;
	return n * f / (f - z * (f - n));
}

vec3 viewPosition(vec2 uv)
{
	float d = linearDepth(texture2D(depthmap, uv).r);
	return vec3((uv * 2.0 - 1.0) / projScale * d, d);
}

#define SAMPLES 8

void main(void)
{
	vec2 uv = varTexCoord.st;
	float z = texture2D(depthmap, uv).r;
	if (z >= 0.99999) {
		gl_FragColor = vec4(1.0);
		return;
	}
	vec3 P = viewPosition(uv);
	// Normal from the neighbours, taking on each axis the side whose depth
	// continues the surface best. (Screen derivatives of the quantized depth
	// tilt the normal from row to row on surfaces seen at a grazing angle,
	// e.g. a lake floor, which showed as horizontal stripes.)
	vec2 tx = vec2(texelSize0.x, 0.0);
	vec2 ty = vec2(0.0, texelSize0.y);
	vec3 Pr = viewPosition(uv + tx), Pl = viewPosition(uv - tx);
	vec3 Pu = viewPosition(uv + ty), Pd = viewPosition(uv - ty);
	vec3 dx = abs(Pr.z - P.z) < abs(P.z - Pl.z) ? Pr - P : P - Pl;
	vec3 dy = abs(Pu.z - P.z) < abs(P.z - Pd.z) ? Pu - P : P - Pd;
	vec3 N = normalize(cross(dx, dy));
	if (dot(N, P) > 0.0)
		N = -N;

	// world-space radius (BS units, 10 = one node), projected to uv space
	const float radius = 10.0;
	vec2 rUV = min(radius * projScale * 0.5 / P.z, vec2(0.15));
	// 2x2 pattern of rotations; the final pass averages each 2x2 block,
	// which turns 8 samples per pixel into 32 effective ones
	vec2 cell = mod(floor(gl_FragCoord.xy), 2.0);
	float noise = (cell.x * 2.0 + cell.y + 0.5) * 0.25;
	float angle = noise * 6.2831853;
	float occlusion = 0.0;
	for (int i = 0; i < SAMPLES; i++) {
		float fi = float(i);
		float a = angle + fi * 2.3999632; // golden angle spiral
		float r = (fi + 0.5 + noise * 0.5) / float(SAMPLES);
		vec2 suv = uv + vec2(cos(a), sin(a)) * rUV * r;
		vec3 S = viewPosition(suv);
		vec3 v = S - P;
		float dist2 = dot(v, v);
		// small depth-proportional bias avoids self occlusion on grazing planes
		// (a bit more on grazing planes, where depth precision is lowest)
		float grazing = 1.0 - abs(dot(N, normalize(P)));
		// Only occluders that stand out by more than ~0.35 nodes count:
		// shallow bumps such as water waves (seen at a low angle they line
		// up into rows of troughs) must not get moving dark stripes.
		float nv = (dot(v, N) - (0.004 + 0.012 * grazing * grazing) * P.z - 3.5) *
			inversesqrt(dist2 + 1e-4);
		// ignore samples far outside the radius (avoids dark halos)
		float range = clamp(radius * radius * 2.0 / (dist2 + 1e-3) - 0.5, 0.0, 1.0);
		occlusion += max(nv - 0.1, 0.0) * range;
	}
	occlusion /= float(SAMPLES);
	float ao = clamp(1.0 - 2.6 * ssaoStrength * occlusion, 0.0, 1.0);
	ao *= ao;
	// fade out in the distance where it would just add noise
	ao = mix(ao, 1.0, smoothstep(0.15, 0.5, P.z / cameraNearFar.y));
	gl_FragColor = vec4(ao, ao, ao, 1.0);
}
