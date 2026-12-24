// Copy of the rendered scene for screen-space reflections.
// rgb = scene color, a = linear view depth in nodes.
#define rendered texture0
#define depthmap texture1

uniform sampler2D rendered;
uniform sampler2D depthmap;
uniform vec2 cameraNearFar;

CENTROID_ VARYING_ mediump vec2 varTexCoord;

void main(void)
{
	vec2 uv = varTexCoord.st;
	vec3 color = texture2D(rendered, uv).rgb;
	float z = texture2D(depthmap, uv).r;
	float n = cameraNearFar.x;
	float f = cameraNearFar.y;
	// window depth -> view depth (BS units) -> nodes
	float linearDepth = n * f / (f - z * (f - n));
	gl_FragColor = vec4(color, linearDepth * 0.1);
}
