uniform mat4 mWorld;

#ifdef ENABLE_NIGHT_SKY
// star: rgb = colour * brightness, a = twinkle phase; uv = corner (0..1)
// Milky Way band: uv = (2, 2)
VARYING_ lowp vec4 varColor;
VARYING_ mediump vec2 varTexCoord;
// direction on the star sphere (rotates with the sky)
VARYING_ vec3 vDir;
// altitude above the horizon (world)
VARYING_ float vAltitude;
#endif

void main(void)
{
	gl_Position = mWorldViewProj * inVertexPosition;
#ifdef ENABLE_NIGHT_SKY
	varColor = inVertexColor;
	varTexCoord = inTexCoord0.st;
	vDir = inVertexPosition.xyz;
	vAltitude = normalize(mat3(mWorld) * inVertexPosition.xyz).y;
#endif
}
