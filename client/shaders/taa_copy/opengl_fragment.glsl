// TAA result back into the scene colour, lightly sharpened to make up for
// the softness of the temporal blend (the history itself stays unsharpened).

#if defined(GL_ES) && defined(GL_FRAGMENT_PRECISION_HIGH)
precision highp float;
#endif

#define resolved texture0

uniform sampler2D resolved;
uniform vec2 texelSize0;

CENTROID_ VARYING_ mediump vec2 varTexCoord;

void main(void)
{
	vec2 uv = varTexCoord.st;
	vec3 c = texture2D(resolved, uv).rgb;
	vec3 n = texture2D(resolved, uv + vec2(0.0, texelSize0.y)).rgb;
	vec3 s = texture2D(resolved, uv - vec2(0.0, texelSize0.y)).rgb;
	vec3 e = texture2D(resolved, uv + vec2(texelSize0.x, 0.0)).rgb;
	vec3 w = texture2D(resolved, uv - vec2(texelSize0.x, 0.0)).rgb;
	// limit the sharpening near high contrast (no halos)
	vec3 mn = min(c, min(min(n, s), min(e, w)));
	vec3 mx = max(c, max(max(n, s), max(e, w)));
	vec3 sharp = c + (4.0 * c - n - s - e - w) * 0.25;
	gl_FragColor = vec4(clamp(sharp, mn, mx), 1.0);
}
