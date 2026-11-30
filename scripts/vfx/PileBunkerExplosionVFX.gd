class_name PileBunkerExplosionVFX
extends Node3D

const DEBRIS_COUNT := 14
const GROUND_BOUNCE_Y := 0.15
const GRAVITY_ACCEL := 18.0

@export var lifetime: float = 2.2
@export var flash_duration: float = 0.22
@export var light_duration: float = 0.36

var _elapsed: float = 0.0
var _triggered: bool = false
var _origin_y: float = 0.0

var _flash_mesh: MeshInstance3D = null
var _flash_material: StandardMaterial3D = null
var _flash_light: OmniLight3D = null
var _initial_light_energy: float = 10.0

var _particle_nodes: Array[CPUParticles3D] = []
var _debris_items: Array[Dictionary] = []


static func spawn_at(
	parent: Node,
	world_pos: Vector3,
	armor_color: Color = Color(0.35, 0.38, 0.32, 1.0)
) -> PileBunkerExplosionVFX:
	var vfx := PileBunkerExplosionVFX.new()
	vfx.name = "PileBunkerExplosionVFX"
	vfx._origin_y = world_pos.y
	if parent != null:
		parent.add_child(vfx)
		if vfx.is_inside_tree():
			vfx.global_position = world_pos
		else:
			vfx.position = world_pos
	else:
		vfx.position = world_pos
	vfx.trigger(armor_color)
	return vfx


func trigger(armor_color: Color = Color(0.35, 0.38, 0.32, 1.0)) -> void:
	if _triggered:
		return
	_triggered = true
	_elapsed = 0.0
	if is_inside_tree():
		_origin_y = global_position.y
	else:
		_origin_y = position.y

	_build_flash_and_light()
	_build_fireball_and_smoke_particles()
	_build_sparks_particles()
	_build_armor_debris(armor_color)


func get_debris_count() -> int:
	return _debris_items.size()


func _build_flash_and_light() -> void:
	_flash_mesh = MeshInstance3D.new()
	_flash_mesh.name = "ExplosionFlash"
	var sphere := SphereMesh.new()
	sphere.radius = 0.55
	sphere.height = 1.1
	sphere.radial_segments = 12
	sphere.rings = 8
	_flash_mesh.mesh = sphere

	_flash_material = StandardMaterial3D.new()
	_flash_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_flash_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_flash_material.albedo_color = Color(1.0, 0.90, 0.62, 0.96)
	_flash_material.emission_enabled = true
	_flash_material.emission = Color(1.0, 0.62, 0.18, 1.0)
	_flash_material.emission_energy_multiplier = 4.5
	_flash_mesh.material_override = _flash_material
	_flash_mesh.scale = Vector3.ONE * 0.6
	add_child(_flash_mesh)

	_flash_light = OmniLight3D.new()
	_flash_light.name = "ExplosionLight"
	_flash_light.light_color = Color(1.0, 0.64, 0.24, 1.0)
	_flash_light.light_energy = _initial_light_energy
	_flash_light.omni_range = 16.0
	_flash_light.omni_attenuation = 1.35
	_flash_light.shadow_enabled = false
	add_child(_flash_light)


func _build_fireball_and_smoke_particles() -> void:
	# Core fireball burst
	var fireball := CPUParticles3D.new()
	fireball.name = "FireballParticles"
	fireball.amount = 24
	fireball.lifetime = 0.95
	fireball.one_shot = true
	fireball.explosiveness = 0.92
	fireball.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	fireball.emission_sphere_radius = 0.55
	fireball.direction = Vector3(0.0, 0.6, 0.0)
	fireball.spread = 180.0
	fireball.gravity = Vector3(0.0, 2.4, 0.0)
	fireball.initial_velocity_min = 3.2
	fireball.initial_velocity_max = 9.2
	fireball.damping_min = 2.5
	fireball.damping_max = 4.5
	fireball.scale_amount_min = 0.65
	fireball.scale_amount_max = 1.85

	var fb_mesh := SphereMesh.new()
	fb_mesh.radius = 0.36
	fb_mesh.height = 0.72
	fb_mesh.radial_segments = 8
	fb_mesh.rings = 6
	var fb_mat := StandardMaterial3D.new()
	fb_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fb_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fb_mat.vertex_color_use_as_albedo = true
	fb_mesh.material = fb_mat
	fireball.mesh = fb_mesh

	var fb_ramp := Gradient.new()
	fb_ramp.offsets = PackedFloat32Array([0.0, 0.25, 0.62, 1.0])
	fb_ramp.colors = PackedColorArray([
		Color(1.0, 0.92, 0.55, 0.95),
		Color(1.0, 0.44, 0.08, 0.88),
		Color(0.24, 0.14, 0.10, 0.65),
		Color(0.10, 0.10, 0.10, 0.0),
	])
	fireball.color_ramp = fb_ramp
	add_child(fireball)
	fireball.emitting = true
	_particle_nodes.append(fireball)

	# Heavy dark blast smoke cloud
	var smoke := CPUParticles3D.new()
	smoke.name = "BlastSmokeParticles"
	smoke.amount = 20
	smoke.lifetime = 1.75
	smoke.one_shot = true
	smoke.explosiveness = 0.86
	smoke.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	smoke.emission_sphere_radius = 0.85
	smoke.direction = Vector3(0.0, 1.0, 0.0)
	smoke.spread = 155.0
	smoke.gravity = Vector3(0.0, 1.4, 0.0)
	smoke.initial_velocity_min = 2.0
	smoke.initial_velocity_max = 6.5
	smoke.damping_min = 1.8
	smoke.damping_max = 3.2
	smoke.scale_amount_min = 0.9
	smoke.scale_amount_max = 2.4

	var sm_mesh := SphereMesh.new()
	sm_mesh.radius = 0.48
	sm_mesh.height = 0.96
	sm_mesh.radial_segments = 8
	sm_mesh.rings = 6
	var sm_mat := StandardMaterial3D.new()
	sm_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	sm_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm_mat.vertex_color_use_as_albedo = true
	sm_mat.roughness = 0.95
	sm_mesh.material = sm_mat
	smoke.mesh = sm_mesh

	var sm_ramp := Gradient.new()
	sm_ramp.offsets = PackedFloat32Array([0.0, 0.22, 0.72, 1.0])
	sm_ramp.colors = PackedColorArray([
		Color(0.32, 0.26, 0.22, 0.0),
		Color(0.18, 0.17, 0.16, 0.72),
		Color(0.12, 0.12, 0.12, 0.42),
		Color(0.08, 0.08, 0.08, 0.0),
	])
	smoke.color_ramp = sm_ramp
	add_child(smoke)
	smoke.emitting = true
	_particle_nodes.append(smoke)


func _build_sparks_particles() -> void:
	var sparks := CPUParticles3D.new()
	sparks.name = "HotSparksParticles"
	sparks.amount = 38
	sparks.lifetime = 0.88
	sparks.one_shot = true
	sparks.explosiveness = 0.96
	sparks.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	sparks.emission_sphere_radius = 0.35
	sparks.direction = Vector3(0.0, 0.7, 0.0)
	sparks.spread = 180.0
	sparks.gravity = Vector3(0.0, -14.5, 0.0)
	sparks.initial_velocity_min = 9.5
	sparks.initial_velocity_max = 21.0
	sparks.damping_min = 1.2
	sparks.damping_max = 2.6
	sparks.particle_flag_align_y = true
	sparks.scale_amount_min = 0.7
	sparks.scale_amount_max = 1.35

	var spark_mesh := BoxMesh.new()
	spark_mesh.size = Vector3(0.045, 0.34, 0.045)
	var spark_mat := StandardMaterial3D.new()
	spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	spark_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	spark_mat.vertex_color_use_as_albedo = true
	spark_mesh.material = spark_mat
	sparks.mesh = spark_mesh

	var sp_ramp := Gradient.new()
	sp_ramp.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	sp_ramp.colors = PackedColorArray([
		Color(1.0, 0.96, 0.75, 1.0),
		Color(1.0, 0.56, 0.14, 0.95),
		Color(0.85, 0.18, 0.04, 0.0),
	])
	sparks.color_ramp = sp_ramp
	add_child(sparks)
	sparks.emitting = true
	_particle_nodes.append(sparks)


func _build_armor_debris(armor_color: Color) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20260701 + int(absf(_origin_y * 100.0))

	var dark_metal := Color(0.16, 0.17, 0.19, 1.0)
	var scorched_armor := armor_color.darkened(0.22)

	for i in range(DEBRIS_COUNT):
		var shard := MeshInstance3D.new()
		shard.name = "ArmorDebris_%02d" % i

		var box := BoxMesh.new()
		var is_plate := (i % 3 != 2)
		if is_plate:
			# Angled armor plate slab
			box.size = Vector3(
				rng.randf_range(0.32, 0.68),
				rng.randf_range(0.07, 0.14),
				rng.randf_range(0.28, 0.58)
			)
		else:
			# Structural dark metal frame / strut
			box.size = Vector3(
				rng.randf_range(0.12, 0.22),
				rng.randf_range(0.12, 0.22),
				rng.randf_range(0.45, 0.85)
			)
		shard.mesh = box

		var mat := StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		var base_col: Color = armor_color if (i % 3 == 0) else (scorched_armor if (i % 3 == 1) else dark_metal)
		mat.albedo_color = Color(base_col.r, base_col.g, base_col.b, 1.0)
		mat.metallic = 0.48 if is_plate else 0.76
		mat.roughness = 0.56 if is_plate else 0.42
		if i % 4 == 0:
			mat.emission_enabled = true
			mat.emission = Color(0.95, 0.36, 0.06, 1.0)
			mat.emission_energy_multiplier = 0.85
		shard.material_override = mat

		# Radial outward + upward launch with evenly distributed azimuth + jitter
		var angle := (TAU * float(i) / float(DEBRIS_COUNT)) + rng.randf_range(-0.22, 0.22)
		var horiz_speed := rng.randf_range(6.0, 15.0)
		var up_speed := rng.randf_range(5.2, 12.2)
		var start_offset := Vector3(
			cos(angle) * rng.randf_range(0.15, 0.65),
			rng.randf_range(-0.25, 0.55),
			sin(angle) * rng.randf_range(0.15, 0.65)
		)
		shard.position = start_offset
		shard.rotation = Vector3(
			rng.randf_range(0.0, TAU),
			rng.randf_range(0.0, TAU),
			rng.randf_range(0.0, TAU)
		)

		add_child(shard)

		var vel := Vector3(cos(angle) * horiz_speed, up_speed, sin(angle) * horiz_speed)
		var ang_vel := Vector3(
			rng.randf_range(-11.0, 11.0),
			rng.randf_range(-11.0, 11.0),
			rng.randf_range(-11.0, 11.0)
		)
		_debris_items.append({
			"mesh": shard,
			"material": mat,
			"base_color": base_col,
			"velocity": vel,
			"angular_velocity": ang_vel,
		})


func _process(delta: float) -> void:
	if not _triggered:
		return

	_elapsed += delta

	# 1. Expanding & fading explosion flash sphere
	if _flash_mesh != null and is_instance_valid(_flash_mesh):
		if flash_duration > 0.0 and _elapsed < flash_duration:
			var ft := clampf(_elapsed / flash_duration, 0.0, 1.0)
			var ease_out := 1.0 - pow(1.0 - ft, 2.4)
			_flash_mesh.scale = Vector3.ONE * lerpf(0.6, 4.4, ease_out)
			if _flash_material != null:
				_flash_material.albedo_color.a = clampf((1.0 - ft) * 0.96, 0.0, 1.0)
				_flash_material.emission_energy_multiplier = lerpf(4.5, 0.0, ft)
		else:
			_flash_mesh.visible = false

	# 2. OmniLight3D burst decay
	if _flash_light != null and is_instance_valid(_flash_light):
		if light_duration > 0.0 and _elapsed < light_duration:
			var lt := clampf(_elapsed / light_duration, 0.0, 1.0)
			_flash_light.light_energy = _initial_light_energy * pow(1.0 - lt, 2.0)
		else:
			_flash_light.visible = false

	# 3. Flying armor debris physics, ground bounce (world y >= 0.15), and tail fade
	var origin_y := global_position.y if is_inside_tree() else _origin_y
	var local_floor_y := GROUND_BOUNCE_Y - origin_y
	var fade_start := lifetime * 0.65
	var fade_alpha := 1.0
	if _elapsed > fade_start and lifetime > fade_start:
		fade_alpha = clampf(1.0 - ((_elapsed - fade_start) / (lifetime - fade_start)), 0.0, 1.0)

	for item: Dictionary in _debris_items:
		var shard := item.get("mesh", null) as MeshInstance3D
		if shard == null or not is_instance_valid(shard):
			continue
		var vel: Vector3 = item["velocity"]
		var ang_vel: Vector3 = item["angular_velocity"]

		vel.y -= GRAVITY_ACCEL * delta
		shard.position += vel * delta
		shard.rotation += ang_vel * delta

		if shard.position.y < local_floor_y:
			shard.position.y = local_floor_y
			vel.y = absf(vel.y) * 0.34
			if vel.y < 0.45:
				vel.y = 0.0
			vel.x *= 0.68
			vel.z *= 0.68
			ang_vel *= 0.58

		item["velocity"] = vel
		item["angular_velocity"] = ang_vel

		var mat := item.get("material", null) as StandardMaterial3D
		if mat != null:
			mat.albedo_color.a = fade_alpha
			if mat.emission_enabled:
				mat.emission_energy_multiplier = maxf(0.0, 0.85 * (1.0 - clampf(_elapsed / 0.85, 0.0, 1.0)))

	if _elapsed >= lifetime:
		queue_free()
