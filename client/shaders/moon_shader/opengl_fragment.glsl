// The moon with its phase (0 = new, 0.5 = full): the disc is lit from the
// side the sun is on, the dark side keeps a faint earthshine.
uniform sampler2D baseTexture;
uniform float moonPhase;

VARYING_ lowp vec4 varColor;
VARYING_ mediump vec2 varTexCoord;

void main(void)
{
	vec2 uv = varTexCoord;
	vec4 col;
	if (uv.x > 1.5) {
		// untextured moon (plain coloured squares)
		uv -= 2.0;
		col = varColor;
	} else {
		col = texture2D(baseTexture, uv) * varColor;
	}
	vec2 p = uv * 2.0 - 1.0;
	float r2 = dot(p, p);
	if (r2 < 1.0) {
		vec3 n = vec3(p.x, p.y, sqrt(1.0 - r2));
		float a = moonPhase * 6.2832;
		vec3 L = vec3(sin(a), 0.0, -cos(a));
		float lit = smoothstep(-0.06, 0.1, dot(n, L));
		col.rgb *= mix(0.07, 1.0, lit);
	}
	gl_FragColor = col;
}
