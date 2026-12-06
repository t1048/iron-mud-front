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

uniform float mech_ground_y = 0.0;
uniform mat4 body_inv_transform = mat4(1.0);

uniform vec4 soot_color : source_color = vec4(0.035, 0.035, 0.04, 1.0);
uniform float soot_amount : hint_range(0.0, 1.0) = 0.0;
uniform float soot_scale : hint_range(0.5, 20.0) = 5.5;
uniform int scorch_count = 0;
uniform vec4 scorch_points[8];

uniform float base_roughness : hint_range(0.0, 1.0) = 0.78;
uniform float base_metallic : hint_range(0.0, 1.0) = 0.35;

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec3 v_local_pos;

float hash21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float value_noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);

	float n00 = hash21(i);
	float n10 = hash21(i + vec2(1.0, 0.0));
	float n01 = hash21(i + vec2(0.0, 1.0));
	float n11 = hash21(i + vec2(1.0, 1.0));

	return mix(mix(n00, n10, u.x), mix(n01, n11, u.x), u.y);
}

float fbm2(vec2 p) {
	float v0 = value_noise2(p);
	float v1 = value_noise2(p * 2.07 + vec2(13.1, 7.7));
	return v0 * 0.65 + v1 * 0.35;
}

vec2 project32(vec3 p) {
	return p.xz + vec2(p.y * 0.73, p.y * 0.41);
}

void vertex() {
	v_local_pos = VERTEX;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec2 sample_p2 = project32(v_local_pos);
	vec3 body_pos = (body_inv_transform * vec4(v_world_pos, 1.0)).xyz;
	vec2 body_p2 = project32(body_pos);
	float cam_dist = length(VERTEX);
	float detail_fade = 1.0 - smoothstep(28.0, 70.0, cam_dist);

	// Subtle procedural grime across armor plates.
	float grime_mask = 0.0;
	if (grime_strength > 0.001) {
		float grime_noise = fbm2(sample_p2 * grime_scale);
		grime_mask = clamp(grime_noise * grime_strength, 0.0, 0.85);
	}

	// Procedural rust patches biased toward weathered upward/angled faces (skip entirely when rust_amount <= 0.001).
	float rust_detail = 0.5;
	float rust_mask = 0.0;
	float clamped_rust = clamp(rust_amount, 0.0, 1.0);
	if (clamped_rust > 0.001) {
		rust_detail = fbm2(sample_p2 * (rust_scale * 1.55) + vec2(4.2, 8.7));
		float rust_field = rust_detail;
		if (detail_fade > 0.01) {
			float rust_spots = value_noise2(sample_p2 * (rust_scale * 3.1) + vec2(11.3, 6.1));
			rust_field = mix(rust_detail, rust_detail * 0.72 + rust_spots * 0.28, detail_fade);
		}
		float upward_bias = clamp(v_world_normal.y * 0.20 + 0.80, 0.55, 1.0);
		float rust_threshold = mix(0.84, 0.56, clamped_rust);
		float rust_patch = smoothstep(rust_threshold - 0.07, rust_threshold + 0.09, rust_field * upward_bias);
		rust_mask = clamp(rust_patch * mix(0.35, 0.78, clamped_rust), 0.0, 0.78);
	}

	// Bottom mud-splatter height relative to mech ground level (skip entirely when mud_amount <= 0.001 or above mud band).
	float mud_mask = 0.0;
	float clamped_mud = clamp(mud_amount, 0.0, 1.0);
	if (clamped_mud > 0.001) {
		float rel_y = v_world_pos.y - mech_ground_y;
		float effective_blend = min(mud_blend, 0.35);
		if (rel_y < mud_height + effective_blend * 1.6) {
			float mud_noise = fbm2(body_p2 * 2.8 + vec2(2.1, 6.4));
			float height_with_splatter = rel_y + (mud_noise - 0.5) * effective_blend * 1.1;
			float mud_height_mask = 1.0 - smoothstep(mud_height - effective_blend, mud_height + effective_blend * 0.30, height_with_splatter);
			if (mud_height_mask > 0.001) {
				float mud_speckle = 0.55;
				if (detail_fade > 0.01) {
					mud_speckle = mix(0.55, smoothstep(0.32, 0.78, value_noise2(body_p2 * 10.5)), detail_fade);
				}
				mud_mask = clamp(mud_height_mask * mix(0.30, 0.95, mud_speckle) * clamped_mud * 0.82, 0.0, 0.76);
			}
		}
	}

	// Gunpowder residue / black carbon soot (skip entirely when soot_amount <= 0.001).
	float soot_mask = 0.0;
	float clamped_soot = clamp(soot_amount, 0.0, 1.0);
	if (clamped_soot > 0.001) {
		float soot_noise = fbm2(sample_p2 * soot_scale + vec2(9.4, 2.6));
		float soot_field = soot_noise;
		if (detail_fade > 0.01) {
			float soot_grain = value_noise2(sample_p2 * (soot_scale * 2.8) + vec2(1.7, 3.9));
			soot_field = mix(soot_noise, soot_noise * 0.72 + soot_grain * 0.28, detail_fade);
		}
		float soot_threshold = mix(0.84, 0.54, clamped_soot);
		float soot_patch = smoothstep(soot_threshold - 0.10, soot_threshold + 0.12, soot_field);
		soot_mask = clamp(soot_patch * mix(0.30, 0.72, clamped_soot), 0.0, 0.72);
	}

	// Localized bullet/explosion scorch carbon marks locked to body space (early radius rejection before noise).
	float scorch_mask = 0.0;
	if (scorch_count > 0) {
		for (int i = 0; i < 8; i++) {
			if (i >= scorch_count) {
				break;
			}
			vec4 sp = scorch_points[i];
			float radius = max(sp.w, 0.04);
			vec3 diff = body_pos - sp.xyz;
			float max_r = radius * 1.35;
			if (dot(diff, diff) > max_r * max_r) {
				continue;
			}
			float dist = length(diff);
			float jagged = (value_noise2(body_p2 * 9.5 + vec2(float(i) * 3.7, float(i) * 1.9)) - 0.5) * radius * 0.55;
			float spot = 1.0 - smoothstep(radius * 0.18, radius, dist + jagged);
			scorch_mask = max(scorch_mask, spot);
		}
	}
	float carbon_mask = clamp(max(soot_mask, scorch_mask * 0.85), 0.0, 0.85);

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
	if (rust_mask > 0.001) {
		vec3 rust_shaded = mix(rust_color.rgb * 0.72, rust_color.rgb, smoothstep(0.25, 0.85, rust_detail));
		col = mix(col, rust_shaded, rust_mask);
	}
	col = mix(col, mud_color.rgb, mud_mask);
	col = mix(col, soot_color.rgb, carbon_mask);

	// Matte military finish: rust, mud, and burnt carbon soot dull specular and kill metallic sheen.
	float weathering = clamp(max(max(rust_mask, mud_mask), carbon_mask), 0.0, 1.0);
	float final_roughness = mix(base_roughness, 0.97, clamp(weathering + grime_mask * 0.35, 0.0, 1.0));
	float final_metallic = mix(base_metallic, 0.03, weathering);

	ALBEDO = col;
	ROUGHNESS = clamp(final_roughness, 0.05, 1.0);
	METALLIC = clamp(final_metallic, 0.0, 1.0);
	SPECULAR = mix(0.32, 0.10, weathering);
}
