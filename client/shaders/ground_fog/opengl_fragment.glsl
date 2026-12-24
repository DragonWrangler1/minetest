// Ground fog: mist settling over rivers and lakes and in valleys around dawn,
// low cloud clinging to the mountains. Full resolution, drawn onto the scene
// after the clouds (blending: dst = src.rgb + dst * src.a).

#if defined(GL_ES) && defined(GL_FRAGMENT_PRECISION_HIGH)
precision highp float;
#endif

#define depthmap texture0
#define noiseAtlas texture1
#define groundFogMap texture2

uniform sampler2D depthmap;
uniform sampler2D noiseAtlas;
uniform sampler2D groundFogMap;

uniform mat4 cloudInvViewProj;  // NDC -> camera-relative world (BS units)
uniform vec4 cloudLayer;        // (w: frame counter)
uniform vec3 cloudLightDir;
uniform vec3 cloudLightColor;   // linear
uniform vec3 cloudAmbientTop;   // gamma
uniform vec3 cloudAmbientBottom;// gamma
uniform vec3 cloudHorizon;      // gamma

uniform vec4 fogParams;  // valley/river amount, mountain amount, mountain band base, top (y)
uniform vec4 fogField;   // base y, field size (nodes), fog slab floor y, ceiling y
uniform vec4 fogCamera;  // camera x, z in the field, camera y, time (s)

CENTROID_ VARYING_ mediump vec2 varTexCoord;

const float BS = 10.0;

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

float hg(float cosT, float g)
{
	float g2 = g * g;
	return (1.0 - g2) / pow(1.0 + g2 - 2.0 * g * cosT, 1.5);
}

/*
	Ground fog

	The fog field (built from the loaded map) tells per 4x4 node cell:
	  x: ground height, y: open water nearby (0..1), z: its level,
	  w: ground height smoothed over ~40 nodes
	p: (x, z in the field, world y), in nodes
*/
vec4 fogCell(vec2 q)
{
	vec4 f = texture2D(groundFogMap, q / fogField.y);
	return vec4(fogField.x + f.r * 510.0, f.g, fogField.x + f.b * 510.0, fogField.x + f.a * 510.0);
}

float fogDensity(vec3 p, vec4 c)
{
	float y = p.y;
	if (y < c.x - 1.0)
		return 0.0;
	// fade out towards the edge of the field
	vec2 e = min(p.xz, fogField.y - p.xz);
	float edge = smoothstep(0.0, 64.0, min(e.x, e.y));
	if (edge <= 0.0)
		return 0.0;

	// slowly drifting, rolling billows
	float time = fogCamera.w;
	vec4 n = noise3(vec3(p.x, p.z, y * 3.0) / 96.0 +
		vec3(time * 0.0021, time * 0.0013, time * 0.0009));
	// and finer wisps that drift faster
	vec4 m = noise3(vec3(p.x, p.z, y * 2.0) / 26.0 +
		vec3(time * 0.0061, time * 0.0043, time * 0.0035));
	float billow = n.r * 0.45 + n.g * 0.25 + m.r * 0.3;

	float d = 0.0;
	float amount = fogParams.x;
	if (amount > 0.0) {
		float wl = c.z;
		float smoothG = c.w;
		// over rivers and lakes: a flat layer hugging the water, deeper
		// where the water lies at the bottom of a valley
		float top = wl + mix(1.5, 7.0, amount) +
			0.3 * clamp(smoothG - wl, 0.0, 30.0) * amount + (billow - 0.5) * 4.0;
		d += c.y * smoothstep(top, top - 3.0, y) * smoothstep(wl - 0.5, wl + 0.5, y);
		// cold air pools in hollows and valleys: fog with a level top
		float valley = smoothG - c.x;
		float vtop = c.x + valley * mix(0.15, 0.45, amount) + (billow - 0.5) * 4.0;
		d += smoothstep(1.0, 10.0, valley) * 0.75 * smoothstep(vtop, vtop - 4.0, y);
		d *= amount;
	}

	float mountain = fogParams.y;
	if (mountain > 0.0) {
		// a band of low cloud around the mountains: clinging to the slopes,
		// caps on the peaks, torn into patches
		float base = fogParams.z + (n.b - 0.5) * 10.0;
		float top = fogParams.w + (n.a - 0.5) * 10.0;
		float band = smoothstep(base, base + 6.0, y) * smoothstep(top, top - 10.0, y);
		float high = smoothstep(fogParams.z - 30.0, fogParams.z + 8.0, max(c.x, c.w));
		float patches = smoothstep(0.38, 0.72, billow + 0.2 * (high - 0.5));
		d += band * high * patches * mountain * 1.2;
	}
	// thick billows and thin gaps
	return d * edge * smoothstep(0.15, 0.75, billow) * 1.6;
}

// Returns premultiplied light (linear) and transmittance
vec4 groundFog(vec3 dir, float tScene, float jitter)
{
	float cy = fogCamera.z;
	float y0 = fogField.z;
	float y1 = fogField.w;
	// (the field reaches ~230 nodes from the camera)
	float tMax = min(tScene, 300.0);
	float tA = 0.0, tB = tMax;
	if (abs(dir.y) > 1e-5) {
		float ta = (y0 - cy) / dir.y;
		float tb = (y1 - cy) / dir.y;
		tA = max(min(ta, tb), 0.0);
		tB = min(max(ta, tb), tMax);
	} else if (cy < y0 || cy > y1) {
		tB = -1.0;
	}
	if (tB <= tA)
		return vec4(0.0, 0.0, 0.0, 1.0);

	vec3 L = cloudLightDir;
	float cosT = dot(dir, L);
	float ph = mix(hg(cosT, 0.6), hg(cosT, -0.15), 0.4) * 0.6 + 0.25;
	vec3 ambTop = pow(cloudAmbientTop, vec3(2.2));
	vec3 ambBottom = pow(cloudAmbientBottom, vec3(2.2));
	vec3 amb = mix(ambBottom, ambTop, 0.65);
	// many scattering events in the droplets wash out the sky's blue:
	// mist looks white-grey, not like a blue tint
	amb = mix(amb, vec3(dot(amb, vec3(0.2126, 0.7152, 0.0722))), 0.55) * 1.2;
	vec3 hor = pow(cloudHorizon, vec3(2.2));

	const float SIGMA = 0.09; // per node at density 1
	float stepLen = (tB - tA) / float(GROUND_FOG_STEPS);
	vec3 cam = vec3(fogCamera.x, cy, fogCamera.y);
	float T = 1.0;
	vec3 Lsum = vec3(0.0);
	for (int i = 0; i < GROUND_FOG_STEPS; i++) {
		float t = tA + (float(i) + jitter) * stepLen;
		vec3 p = cam + dir * t;
		vec4 c = fogCell(p.xz);
		float d = fogDensity(p, c);
		if (d <= 0.001)
			continue;
		// the low sun is hidden behind hills and valley sides
		float vis = 1.0;
		if (L.y > 0.0) {
			for (int j = 1; j <= 2; j++) {
				float k = float(j * j) * 6.0;
				vec3 q = p + L * k;
				vis *= 1.0 - smoothstep(-1.0, 2.0, fogCell(q.xz).x - q.y);
			}
		}
		// light reaching into the fog from above
		vis *= exp(-d * 0.8);
		vec3 S = amb * (0.75 + 0.25 * vis) + cloudLightColor * ph * vis;
		// distant fog fades into the haze like the land around it
		S = mix(S, hor, (1.0 - exp(-t / 700.0)) * 0.6);
		float Ts = exp(-d * SIGMA * stepLen);
		Lsum += S * T * (1.0 - Ts);
		T *= Ts;
		if (T < 0.01)
			break;
	}
	return vec4(Lsum, T);
}

void main(void)
{
	vec2 uv = varTexCoord.st;
	float depth = texture2D(depthmap, uv).r;
	vec2 ndc = uv * 2.0 - 1.0;
	vec4 farp = cloudInvViewProj * vec4(ndc, 1.0, 1.0);
	vec3 dir = normalize(farp.xyz / farp.w);
	float tScene = 1e5;
	if (depth < 1.0) {
		vec4 pp = cloudInvViewProj * vec4(ndc, depth * 2.0 - 1.0, 1.0);
		tScene = length(pp.xyz / pp.w) / BS;
	}

	// interleaved gradient noise against banding (animated only when TAA
	// averages it out)
	vec2 pix = gl_FragCoord.xy;
#if GROUND_FOG_TAA
	pix += vec2(5.588238) * mod(cloudLayer.w, 64.0);
#endif
	float jitter = fract(52.9829189 * fract(dot(pix, vec2(0.06711056, 0.00583715))));

	vec4 fog = groundFog(dir, tScene, jitter);

	// back to the (gamma) colour space of the scene
	float a = 1.0 - fog.a;
	vec3 col = a > 1e-4 ? fog.rgb / a : vec3(0.0);
	col = pow(max(col, vec3(0.0)), vec3(1.0 / 2.2));
	gl_FragColor = vec4(col * a, fog.a);
}
