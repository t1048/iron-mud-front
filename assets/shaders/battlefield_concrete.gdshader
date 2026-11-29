shader_type spatial;
render_mode cull_back, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform bool use_albedo_tex = false;
uniform float tex_scale : hint_range(0.02, 5.0) = 0.22;
uniform float tex_blend : hint_range(0.0, 1.0) = 0.82;
uniform float tex_tint_strength : hint_range(0.0, 1.0) = 0.35;

uniform vec4 concrete_color : source_color = vec4(0.42, 0.41, 0.38, 1.0);
uniform vec4 stain_color : source_color = vec4(0.20, 0.19, 0.17, 1.0);
uniform vec4 crack_color : source_color = vec4(0.12, 0.11, 0.10, 1.0);
uniform vec4 mud_edge_color : source_color = vec4(0.25, 0.19, 0.13, 1.0);

uniform float world_scale : hint_range(0.05, 5.0) = 0.35;
uniform float grime_strength : hint_range(0.0, 1.0) = 0.45;
uniform float crack_strength : hint_range(0.0, 1.0) = 0.55;
uniform float mud_height : hint_range(-5.0, 5.0) = 0.6;
uniform float mud_blend : hint_range(0.05, 3.0) = 0.5;
uniform float mud_strength : hint_range(0.0, 1.0) = 0.6;

uniform float base_roughness : hint_range(0.0, 1.0) = 0.92;
uniform float metallic_value : hint_range(0.0, 1.0) = 0.0;

varying vec3 v_world_pos;
varying vec3 v_world_normal;

float hash31(vec3 p) {
	vec3 p3 = fract(p * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float value_noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * (3.0 - 2.0 * f);

	float n000 = hash31(i + vec3(0.0, 0.0, 0.0));
	float n100 = hash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash31(i + vec3(1.0, 1.0, 1.0));

	float nx00 = mix(n000, n100, u.x);
	float nx10 = mix(n010, n110, u.x);
	float nx01 = mix(n001, n101, u.x);
	float nx11 = mix(n011, n111, u.x);

	float nxy0 = mix(nx00, nx10, u.y);
	float nxy1 = mix(nx01, nx11, u.y);
	return mix(nxy0, nxy1, u.z);
}

float fbm3(vec3 p) {
	float value = 0.0;
	float amplitude = 0.55;
	vec3 pos = p;
	for (int i = 0; i < 3; i++) {
		value += amplitude * value_noise3(pos);
		pos = pos * 2.13 + vec3(9.4, 3.8, 11.2);
		amplitude *= 0.5;
	}
	return value;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 wp = v_world_pos * world_scale;

	// Broad world-space weathered concrete grime and fine grit.
	float broad_grime = fbm3(wp);
	float fine_grit = value_noise3(wp * 8.5);
	float grime_mask = clamp(broad_grime * grime_strength + (fine_grit - 0.5) * 0.14, 0.0, 0.9);

	// Procedural crack lines using ridged noise contours.
	float crack_field_a = abs(fbm3(wp * 2.4 + vec3(5.1, 2.3, 1.7)) - 0.5);
	float crack_field_b = abs(fbm3(wp * 4.8 + vec3(12.7, 6.4, 3.9)) - 0.5);
	float crack_line_a = 1.0 - smoothstep(0.01, 0.055, crack_field_a);
	float crack_line_b = 1.0 - smoothstep(0.01, 0.045, crack_field_b);
	float crack_mask = clamp(max(crack_line_a, crack_line_b * 0.65) * crack_strength, 0.0, 1.0);

	// Mud edge tint near ground level and damp lower edges.
	float mud_noise = fbm3(v_world_pos * 1.35 + vec3(3.2, 0.0, 7.8));
	float mud_edge_h = v_world_pos.y + (mud_noise - 0.5) * mud_blend;
	float low_mask = 1.0 - smoothstep(mud_height - mud_blend, mud_height + mud_blend * 0.4, mud_edge_h);
	float wall_damp = mix(1.0, 0.72, clamp(abs(v_world_normal.y), 0.0, 1.0));
	float mud_mask = clamp(low_mask * wall_damp * mud_strength, 0.0, 1.0);

	vec3 col = concrete_color.rgb;
	if (use_albedo_tex) {
		vec3 n_abs = pow(abs(normalize(v_world_normal)), vec3(4.0));
		float n_sum = max(n_abs.x + n_abs.y + n_abs.z, 0.0001);
		n_abs /= n_sum;
		vec3 tex_x = texture(albedo_tex, v_world_pos.zy * tex_scale).rgb;
		vec3 tex_y = texture(albedo_tex, v_world_pos.xz * tex_scale).rgb;
		vec3 tex_z = texture(albedo_tex, v_world_pos.xy * tex_scale).rgb;
		vec3 tri_col = tex_x * n_abs.x + tex_y * n_abs.y + tex_z * n_abs.z;
		vec3 tinted_tex = mix(tri_col, tri_col * concrete_color.rgb * 1.9, tex_tint_strength);
		col = mix(col, tinted_tex, tex_blend);
	}
	col = mix(col, stain_color.rgb, grime_mask * (use_albedo_tex ? 0.55 : 1.0));
	col = mix(col, crack_color.rgb, crack_mask * (use_albedo_tex ? 0.65 : 1.0));
	col = mix(col, mud_edge_color.rgb, mud_mask);

	ALBEDO = col;
	ROUGHNESS = clamp(mix(base_roughness, 0.98, max(mud_mask, crack_mask * 0.5)), 0.1, 1.0);
	METALLIC = metallic_value;
	SPECULAR = mix(0.22, 0.14, mud_mask);
}
