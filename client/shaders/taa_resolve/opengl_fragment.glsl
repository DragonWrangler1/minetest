// Temporal anti-aliasing resolve.
// Reprojects last frame's result to this frame using the depth buffer and
// the camera motion, keeps it only as far as it matches the colours around
// the pixel (no ghosting) and blends in the new, jittered frame.

#if defined(GL_ES) && defined(GL_FRAGMENT_PRECISION_HIGH)
precision highp float;
#endif

#define colorTex texture0
#define depthmap texture1
#define historyTex texture2

uniform sampler2D colorTex;
uniform sampler2D depthmap;
uniform sampler2D historyTex;

uniform mat4 taaInvViewProj;   // NDC -> camera-relative world (unjittered)
uniform mat4 taaPrevViewProj;  // camera-relative world -> last frame's NDC
uniform vec3 taaCameraDelta;   // camera motion since last frame
uniform vec4 taaParams;        // reset, jitter (NDC) xy
uniform vec2 texelSize0;

CENTROID_ VARYING_ mediump vec2 varTexCoord;

vec3 toYCoCg(vec3 c)
{
	return vec3(dot(c, vec3(0.25, 0.5, 0.25)), dot(c, vec3(0.5, 0.0, -0.5)),
		dot(c, vec3(-0.25, 0.5, -0.25)));
}

vec3 fromYCoCg(vec3 c)
{
	return vec3(c.x + c.y - c.z, c.x + c.z, c.x - c.y - c.z);
}

// bright pixels must not dominate the blend (they would flicker)
vec3 compress(vec3 c)
{
	return c / (1.0 + max(max(c.r, c.g), c.b));
}

vec3 uncompress(vec3 c)
{
	return c / max(1.0 - max(max(c.r, c.g), c.b), 1e-3);
}

void main(void)
{
	vec2 uv = varTexCoord.st;
	vec3 cur = compress(texture2D(colorTex, uv).rgb);

	// colour neighbourhood (3x3), and the closest depth around the pixel
	// (so edges take the motion of the foreground)
	vec3 m1 = vec3(0.0), m2 = vec3(0.0);
	vec3 cmin = vec3(1e9), cmax = vec3(-1e9);
	float depth = 1.0;
	for (int j = -1; j <= 1; j++)
	for (int i = -1; i <= 1; i++) {
		vec2 o = vec2(float(i), float(j)) * texelSize0;
		vec3 c = toYCoCg(compress(texture2D(colorTex, uv + o).rgb));
		m1 += c;
		m2 += c * c;
		cmin = min(cmin, c);
		cmax = max(cmax, c);
		if (i == 0 || j == 0)
			depth = min(depth, texture2D(depthmap, uv + o).r);
	}
	m1 /= 9.0;
	vec3 sigma = sqrt(max(m2 / 9.0 - m1 * m1, vec3(0.0)));

	if (taaParams.x > 0.5) {
		gl_FragColor = vec4(uncompress(cur), 1.0);
		return;
	}

	// where was this point last frame?
	vec2 ndc = uv * 2.0 - 1.0 - taaParams.yz;
	vec2 prevUV;
	if (depth >= 0.99999) {
		// sky: only the camera rotation matters
		vec4 d = taaInvViewProj * vec4(ndc, 1.0, 1.0);
		vec4 q = taaPrevViewProj * vec4(d.xyz / d.w, 0.0);
		prevUV = q.xy / q.w * 0.5 + 0.5;
	} else {
		vec4 p = taaInvViewProj * vec4(ndc, depth * 2.0 - 1.0, 1.0);
		vec3 rel = p.xyz / p.w;
		vec4 q = taaPrevViewProj * vec4(rel + taaCameraDelta, 1.0);
		prevUV = q.xy / q.w * 0.5 + 0.5;
	}
	// The depth at this pixel belongs to the jittered sample position; the
	// motion is that of the point, but the history is centred on pixels:
	// add the jitter back (a still camera then samples exactly `uv`).
	prevUV += taaParams.yz * 0.5;

	if (prevUV.x < 0.0 || prevUV.y < 0.0 || prevUV.x > 1.0 || prevUV.y > 1.0) {
		gl_FragColor = vec4(uncompress(cur), 1.0);
		return;
	}

	vec3 hist = toYCoCg(compress(texture2D(historyTex, prevUV).rgb));
	// clip the history towards the neighbourhood's mean (variance clipping):
	// what no longer matches (moved objects, disocclusions) is dropped
	vec3 lo = max(cmin, m1 - sigma * 1.25);
	vec3 hi = min(cmax, m1 + sigma * 1.25);
	vec3 centre = 0.5 * (hi + lo);
	vec3 ext = max(0.5 * (hi - lo), vec3(1e-4));
	vec3 v = hist - centre;
	vec3 a = abs(v / ext);
	float ma = max(a.x, max(a.y, a.z));
	if (ma > 1.0)
		hist = centre + v / ma;

	// fast motion: trust the new frame more (less smearing)
	vec2 motion = (uv - prevUV) / texelSize0;
	float blend = mix(0.08, 0.25, clamp(length(motion) / 16.0, 0.0, 1.0));
	vec3 res = mix(hist, toYCoCg(cur), blend);
	gl_FragColor = vec4(uncompress(max(fromYCoCg(res), vec3(0.0))), 1.0);
}
