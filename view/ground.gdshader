shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform bool natural = true;
uniform float grid_scale = 50.;
varying vec2 wp;

float hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx)*0.1031);
	q += dot(q,q.yzx+33.33);
	return fract((q.x+q.y)*q.z);
}

float noise(vec2 p) {
	vec2 f = fract(p);
	vec2 i = floor(p);
	f = f*f*(3.-2.*f);
	return mix(mix(hash(i),hash(i+vec2(1,0)),f.x),mix(hash(i+vec2(0,1)),hash(i+1.),f.x),f.y);
}

void vertex(){
	wp = (MODEL_MATRIX*vec4(VERTEX,1.)).xz;
}

void fragment(){
	vec2 uv = wp/grid_scale;
	vec2 grid = abs(fract(uv-0.5)-0.5)/max(fwidth(uv),vec2(0.0001));
	float line = 1.-min(1.,min(grid.x,grid.y));
	float a = noise(wp*0.008)*0.4 + noise(wp*0.035)*0.22 + noise(wp*0.14)*0.14 + noise(wp*0.48)*0.12 + noise(wp*2.4)*0.12;
	vec3 grass = mix(vec3(0.17,0.304,0.24),vec3(0.395,0.51,0.339),a);
	vec3 color = natural ? grass + line*0.026 : vec3(0.26,0.33,0.38)+line*0.085;
	ALBEDO = OUTPUT_IS_SRGB ? color : pow(color,vec3(2.2));
	ROUGHNESS = 1.;
}
