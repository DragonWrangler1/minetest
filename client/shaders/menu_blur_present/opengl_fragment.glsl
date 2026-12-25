// Pause menu blur, last step: upscale the blurred scene to the screen,
// slightly darkened and desaturated so the menu on top stays readable.

#define rendered texture0

uniform sampler2D rendered;

CENTROID_ VARYING_ mediump vec2 varTexCoord;

void main(void)
{
	vec3 c = texture2D(rendered, varTexCoord.st).rgb;
	float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
	c = mix(vec3(luma), c, 0.8) * 0.85;
	gl_FragColor = vec4(c, 1.0);
}
