uniform lowp vec4 materialColor;

#ifdef ENABLE_NIGHT_SKY
uniform float animationTimer;

VARYING_ lowp vec4 varColor;
VARYING_ mediump vec2 varTexCoord;
VARYING_ vec3 vDir;
VARYING_ float vAltitude;

float hash3(vec3 p)
{
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise3(vec3 x)
{
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash3(i), hash3(i + vec3(1.0, 0.0, 0.0)), f.x),
			mix(hash3(i + vec3(0.0, 1.0, 0.0)), hash3(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(hash3(i + vec3(0.0, 0.0, 1.0)), hash3(i + vec3(1.0, 0.0, 1.0)), f.x),
			mix(hash3(i + vec3(0.0, 1.0, 1.0)), hash3(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}

float fbm(vec3 p)
{
	return noise3(p) * 0.5 + noise3(p * 2.03) * 0.25 + noise3(p * 4.1) * 0.15 + noise3(p * 8.3) * 0.1;
}
#endif

void main(void)
{
#ifdef ENABLE_NIGHT_SKY
	// thicker air towards the horizon: fainter, more twinkle
	float airMass = 1.0 - smoothstep(0.0, 0.45, vAltitude);
	float horizon = smoothstep(-0.02, 0.2, vAltitude);
	if (varTexCoord.x > 1.5) {
		// Milky Way: a soft, patchy glow along the band with a dark dust
		// lane, brightest towards the galactic centre
		const vec3 MW_N = vec3(0.35, 0.25, 0.9) / 1.0;
		vec3 d = normalize(vDir);
		vec3 n = normalize(MW_N);
		float lat = dot(d, n);
		float clouds = fbm(d * 5.0);
		float width = 0.16 + 0.08 * clouds;
		float band = exp(-lat * lat / (width * width));
		// galactic centre: a bulge in one direction along the band
		vec3 centreDir = normalize(cross(n, vec3(0.0, 1.0, 0.0)));
		float bulge = pow(max(dot(d, centreDir), 0.0), 3.0);
		band *= 0.55 + 0.9 * bulge;
		float dust = smoothstep(0.45, 0.75, fbm(d * 9.0 + 3.0)) *
			exp(-(lat - 0.02) * (lat - 0.02) / 0.004);
		float glow = band * (0.35 + 0.65 * smoothstep(0.25, 0.8, clouds)) * (1.0 - 0.75 * dust);
		// grainy: unresolved stars
		glow *= 0.8 + 0.4 * noise3(d * 180.0);
		vec3 tint = mix(vec3(0.75, 0.82, 1.0), vec3(1.0, 0.92, 0.8), bulge);
		gl_FragColor = vec4(tint, clamp(glow * 0.32 * materialColor.a * 2.0, 0.0, 1.0) * horizon);
		return;
	}
	// star: soft round point
	vec2 p = varTexCoord * 2.0 - 1.0;
	float r2 = dot(p, p);
	float disc = exp(-r2 * 4.0);
	// twinkle: faster and deeper near the horizon
	float t = animationTimer * 100.0;
	float phase = varColor.a * 6.2832;
	float tw = 0.5 * sin(t * (3.1 + varColor.a * 2.0) + phase) +
		0.5 * sin(t * (7.3 + varColor.a * 3.0) + phase * 2.7);
	float twinkle = 1.0 + tw * mix(0.12, 0.55, airMass);
	vec3 col = varColor.rgb * materialColor.rgb;
	float bright = max(max(varColor.r, varColor.g), varColor.b);
	float a = materialColor.a * disc * twinkle * horizon * (0.45 + 0.8 * bright) * 1.6;
	gl_FragColor = vec4(col / max(bright, 0.05), clamp(a, 0.0, 1.0));
#else
	gl_FragColor = materialColor;
#endif
}
