// Pause menu blur, step 1: quarter-resolution box downsample of the scene.
// Four bilinear taps one texel off centre cover a 4x4 block of source pixels.

#define rendered texture0

uniform sampler2D rendered;
uniform vec2 texelSize0;

CENTROID_ VARYING_ mediump vec2 varTexCoord;

void main(void)
{
	vec2 uv = varTexCoord.st;
	vec3 c = texture2D(rendered, uv + vec2(-1.0, -1.0) * texelSize0).rgb;
	c += texture2D(rendered, uv + vec2( 1.0, -1.0) * texelSize0).rgb;
	c += texture2D(rendered, uv + vec2(-1.0,  1.0) * texelSize0).rgb;
	c += texture2D(rendered, uv + vec2( 1.0,  1.0) * texelSize0).rgb;
	gl_FragColor = vec4(c * 0.25, 1.0);
}
