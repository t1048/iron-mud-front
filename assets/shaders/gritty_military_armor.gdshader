shader_type spatial;
render_mode cull_back, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

uniform vec4 base_albedo : source_color = vec4(0.32, 0.35, 0.25, 1.0);
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, repeat_enable;
uniform bool use_albedo_texture = false;
uniform vec2 uv_scale = vec2(1.0, 1.0);
uniform float texture_tint_mix : hint_range(0.0, 1.0) = 0.18;

uniform vec4 team_accent_color : source_color = vec4(0.22, 0.55, 0.85, 1.0);
uniform float team_accent_strength : hint_range(0.0, 1.0) = 0.0;

uniform vec4 rust_color : source_color = vec4(0.42, 0.19, 0.08, 1.0);
uniform float rust_amount : hint_range(0.0, 1.0) = 0.28;
uniform float rust_scale : hint_range(0.5, 20.0) = 4.5;

uniform vec4 mud_color : source_color = vec4(0.24, 0.18, 0.12, 1.0);
uniform float mud_height : hint_range(-5.0, 5.0) = 0.85;
uniform float mud_blend : hint_range(0.05, 3.0) = 0.55;
uniform float mud_amount : hint_range(0.0, 1.0) = 0.65;

uniform vec4 grime_color : source_color = vec4(0.11, 0.10, 0.09, 1.0);
uniform float grime_strength : hint_range(0.0, 1.0) = 0.32;
uniform float grime_scale : hint_range(0.5, 20.0) = 3.2;

uniform float base_roughness : hint_range(0.0, 1.0) = 0.78;
uniform float base_metallic : hint_range(0.0, 1.0) = 0.35;

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec3 v_local_pos;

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
		pos = pos * 2.07 + vec3(13.1, 7.7, 5.3);
		amplitude *= 0.5;
	}
	return value;
}

void vertex() {
	v_local_pos = VERTEX;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 sample_pos = v_local_pos;

	// Subtle procedural value-noise grime across armor plates.
	float grime_noise = fbm3(sample_pos * grime_scale);
	float grime_mask = clamp(grime_noise * grime_strength, 0.0, 0.85);

	// Procedural rust patches biased toward weathered upward/angled faces.
	float rust_noise = fbm3(sample_pos * rust_scale + vec3(4.2, 1.9, 8.7));
	float upward_bias = clamp(v_world_normal.y * 0.25 + 0.75, 0.4, 1.0);
	float rust_threshold = 1.0 - clamp(rust_amount, 0.0, 1.0);
	float rust_mask = smoothstep(rust_threshold - 0.14, rust_threshold + 0.12, rust_noise * upward_bias);
	rust_mask *= step(0.001, rust_amount);

	// Bottom mud-splatter height with noisy splash edge.
	float mud_noise = fbm3(v_world_pos * 2.4 + vec3(2.1, 0.0, 6.4));
	float height_with_splatter = v_world_pos.y + (mud_noise - 0.5) * mud_blend * 1.15;
	float mud_height_mask = 1.0 - smoothstep(mud_height - mud_blend, mud_height + mud_blend * 0.35, height_with_splatter);
	float mud_speckle = smoothstep(0.28, 0.72, value_noise3(v_world_pos * 9.5));
	float mud_mask = clamp(mud_height_mask * mix(0.65, 1.0, mud_speckle) * mud_amount, 0.0, 1.0);

	// Compose military albedo (texture-driven when bound, flat base_albedo fallback otherwise).
	vec3 col = base_albedo.rgb;
	if (use_albedo_texture) {
		vec3 tex_col = texture(albedo_texture, UV * uv_scale).rgb;
		col = mix(tex_col, tex_col * (base_albedo.rgb * 1.35 + vec3(0.15)), texture_tint_mix);
	}
	if (team_accent_strength > 0.001) {
		col = mix(col, team_accent_color.rgb, clamp(team_accent_strength, 0.0, 0.45));
	}
	col = mix(col, grime_color.rgb, grime_mask);
	col = mix(col, rust_color.rgb, rust_mask);
	col = mix(col, mud_color.rgb, mud_mask);

	// Matte military finish: rust and mud dull specular and kill metallic sheen.
	float weathering = clamp(max(rust_mask, mud_mask), 0.0, 1.0);
	float final_roughness = mix(base_roughness, 0.96, clamp(weathering + grime_mask * 0.35, 0.0, 1.0));
	float final_metallic = mix(base_metallic, 0.04, weathering);

	ALBEDO = col;
	ROUGHNESS = clamp(final_roughness, 0.05, 1.0);
	METALLIC = clamp(final_metallic, 0.0, 1.0);
	SPECULAR = mix(0.32, 0.12, weathering);
}
