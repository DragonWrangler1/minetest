// Volumetric clouds: temporal reprojection + accumulation (reduced resolution)

#if defined(GL_ES) && defined(GL_FRAGMENT_PRECISION_HIGH)
precision highp float;
#endif

#define cloudsRaw texture0
#define cloudsHistory texture1

uniform sampler2D cloudsRaw;
uniform sampler2D cloudsHistory;

uniform mat4 cloudInvViewProj;
uniform mat4 cloudPrevViewProj;
uniform vec3 cloudCamera;
uniform vec3 cloudCameraDelta; // BS units
uniform vec4 cloudLayer;
uniform vec4 cloudMisc;
uniform vec2 cloudLowResTexel;

CENTROID_ VARYING_ mediump vec2 varTexCoord;

const float BS = 10.0;

void main(void)
{
	vec2 uv = varTexCoord.st;
	vec4 cur = texture2D(cloudsRaw, uv);
	float blend = cloudMisc.y;
	if (blend >= 1.0) {
		gl_FragColor = cur;
		return;
	}

	// reproject a point at the middle of the cloud layer
	vec4 farp = cloudInvViewProj * vec4(uv * 2.0 - 1.0, 1.0, 1.0);
	vec3 dir = normalize(farp.xyz / farp.w);
	float mid = 0.5 * (cloudLayer.x + cloudLayer.y);
	float t = 2000.0;
	if (abs(dir.y) > 1e-3) {
		float tm = (mid - cloudCamera.y) / dir.y;
		if (tm > 0.0)
			t = tm;
	}
	t = clamp(t, 40.0, 6000.0);
	vec3 rel = dir * t * BS + cloudCameraDelta;
	vec4 pc = cloudPrevViewProj * vec4(rel, 1.0);
	if (pc.w <= 0.0) {
		gl_FragColor = cur;
		return;
	}
	vec2 puv = pc.xy / pc.w * 0.5 + 0.5;
	if (puv.x < 0.0 || puv.y < 0.0 || puv.x > 1.0 || puv.y > 1.0) {
		gl_FragColor = cur;
		return;
	}

	// clamp the history to the current neighbourhood to avoid ghosting
	vec2 o = cloudLowResTexel;
	vec4 a = texture2D(cloudsRaw, uv + vec2(o.x, 0.0));
	vec4 b = texture2D(cloudsRaw, uv - vec2(o.x, 0.0));
	vec4 c = texture2D(cloudsRaw, uv + vec2(0.0, o.y));
	vec4 d = texture2D(cloudsRaw, uv - vec2(0.0, o.y));
	vec4 mn = min(cur, min(min(a, b), min(c, d)));
	vec4 mx = max(cur, max(max(a, b), max(c, d)));

	vec4 hist = clamp(texture2D(cloudsHistory, puv), mn, mx);
	gl_FragColor = mix(hist, cur, blend);
}
