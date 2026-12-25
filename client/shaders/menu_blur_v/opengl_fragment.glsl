// Pause menu blur: separable 9-tap gaussian (sigma ~2.5 texels), using
// bilinear filtering to read two texels per tap.

#define rendered texture0

uniform sampler2D rendered;
uniform vec2 texelSize0;

CENTROID_ VARYING_ mediump vec2 varTexCoord;

void main(void)
{
	vec2 uv = varTexCoord.st;
	vec2 dir = vec2(0.0, texelSize0.y);
	vec3 c = texture2D(rendered, uv).rgb * 0.1964825501511404;
	c += texture2D(rendered, uv + dir * 1.411764705882353).rgb * 0.2969069646728344;
	c += texture2D(rendered, uv - dir * 1.411764705882353).rgb * 0.2969069646728344;
	c += texture2D(rendered, uv + dir * 3.2941176470588234).rgb * 0.09447039785044732;
	c += texture2D(rendered, uv - dir * 3.2941176470588234).rgb * 0.09447039785044732;
	c += texture2D(rendered, uv + dir * 5.176470588235294).rgb * 0.010381362401148057;
	c += texture2D(rendered, uv - dir * 5.176470588235294).rgb * 0.010381362401148057;
	gl_FragColor = vec4(c, 1.0);
}
