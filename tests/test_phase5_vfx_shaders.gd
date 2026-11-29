extends RefCounted

const ARMOR_SHADER_PATH := "res://assets/shaders/gritty_military_armor.gdshader"
const CONCRETE_SHADER_PATH := "res://assets/shaders/battlefield_concrete.gdshader"
const SHELL_CASING_SCENE_PATH := "res://scenes/vfx/ShellCasingVFX.tscn"
const GUNSMOKE_SCENE_PATH := "res://scenes/vfx/GunsmokeVFX.tscn"
const MUZZLE_FLASH_SCENE_PATH := "res://scenes/vfx/MuzzleFlashVFX.tscn"
const IMPACT_VFX_SCENE_PATH := "res://scenes/vfx/ImpactVFX.tscn"


func test_gritty_military_armor_shader_loads_into_material(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var shader := ResourceLoader.load(ARMOR_SHADER_PATH) as Shader
	check.call(shader != null, "gritty_military_armor.gdshader loads as Shader")
	if shader == null:
		return

	check.call(not shader.code.is_empty(), "gritty_military_armor.gdshader has non-empty code")
	check.call(shader.code.contains("shader_type spatial"), "gritty_military_armor.gdshader is a spatial shader")

	var mat := ShaderMaterial.new()
	mat.shader = shader
	var custom_albedo := Color(0.28, 0.31, 0.22, 1.0)
	mat.set_shader_parameter("base_albedo", custom_albedo)
	mat.set_shader_parameter("rust_amount", 0.45)
	mat.set_shader_parameter("mud_height", 1.1)
	mat.set_shader_parameter("grime_strength", 0.4)

	check.call(mat.shader == shader, "ShaderMaterial binds gritty_military_armor.gdshader")
	check.call(is_equal_approx(float(mat.get_shader_parameter("rust_amount")), 0.45), "rust_amount uniform stores assigned value")
	check.call(is_equal_approx(float(mat.get_shader_parameter("mud_height")), 1.1), "mud_height uniform stores assigned value")

	var mesh_node := MeshInstance3D.new()
	mesh_node.mesh = BoxMesh.new()
	mesh_node.material_override = mat
	tree.root.add_child(mesh_node)
	await tree.process_frame

	check.call(mesh_node.material_override == mat, "MeshInstance3D accepts armor ShaderMaterial")

	mesh_node.queue_free()
	await tree.process_frame


func test_battlefield_concrete_shader_loads_into_material(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var shader := ResourceLoader.load(CONCRETE_SHADER_PATH) as Shader
	check.call(shader != null, "battlefield_concrete.gdshader loads as Shader")
	if shader == null:
		return

	check.call(not shader.code.is_empty(), "battlefield_concrete.gdshader has non-empty code")
	check.call(shader.code.contains("shader_type spatial"), "battlefield_concrete.gdshader is a spatial shader")

	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("grime_strength", 0.5)
	mat.set_shader_parameter("crack_strength", 0.6)
	mat.set_shader_parameter("mud_height", 0.75)

	check.call(mat.shader == shader, "ShaderMaterial binds battlefield_concrete.gdshader")
	check.call(is_equal_approx(float(mat.get_shader_parameter("crack_strength")), 0.6), "crack_strength uniform stores assigned value")

	var mesh_node := MeshInstance3D.new()
	mesh_node.mesh = BoxMesh.new()
	mesh_node.material_override = mat
	tree.root.add_child(mesh_node)
	await tree.process_frame

	check.call(mesh_node.material_override == mat, "MeshInstance3D accepts concrete ShaderMaterial")

	mesh_node.queue_free()
	await tree.process_frame


func test_shell_casing_vfx_trigger_and_auto_cleanup(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(SHELL_CASING_SCENE_PATH) as PackedScene
	check.call(packed != null, "ShellCasingVFX.tscn loads")
	if packed == null:
		return

	var container := Node3D.new()
	container.name = "Phase5ShellCasingTestContainer"
	tree.root.add_child(container)

	var instance: Node = packed.instantiate()
	check.call(instance is ShellCasingVFX, "ShellCasingVFX.tscn instantiates ShellCasingVFX")
	if not (instance is ShellCasingVFX):
		instance.free()
		container.queue_free()
		await tree.process_frame
		return

	var vfx: ShellCasingVFX = instance as ShellCasingVFX
	vfx.lifetime = 0.05
	container.add_child(vfx)
	vfx.trigger(Vector3(1.0, 0.25, 0.0))

	check.call(vfx.is_triggered, "ShellCasingVFX marks is_triggered after trigger()")
	var particles := vfx.get_node_or_null("CasingParticles") as CPUParticles3D
	check.call(particles != null, "ShellCasingVFX has CasingParticles child")
	if particles != null:
		check.call(particles.emitting, "ShellCasingVFX emits casings after trigger()")

	await tree.create_timer(0.12).timeout
	await tree.process_frame
	check.call(not is_instance_valid(vfx), "ShellCasingVFX auto-frees after lifetime")

	container.queue_free()
	await tree.process_frame


func test_gunsmoke_vfx_trigger_fade_and_auto_cleanup(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(GUNSMOKE_SCENE_PATH) as PackedScene
	check.call(packed != null, "GunsmokeVFX.tscn loads")
	if packed == null:
		return

	var container := Node3D.new()
	container.name = "Phase5GunsmokeTestContainer"
	tree.root.add_child(container)

	var instance: Node = packed.instantiate()
	check.call(instance is GunsmokeVFX, "GunsmokeVFX.tscn instantiates GunsmokeVFX")
	if not (instance is GunsmokeVFX):
		instance.free()
		container.queue_free()
		await tree.process_frame
		return

	var vfx: GunsmokeVFX = instance as GunsmokeVFX
	check.call(vfx.lifetime >= 1.0 and vfx.lifetime <= 1.5, "GunsmokeVFX default lifetime is within 1.0-1.5s (got %.2f)" % vfx.lifetime)
	vfx.lifetime = 0.06
	container.add_child(vfx)
	vfx.trigger(Vector3(0.0, 0.0, -1.0))

	check.call(vfx.is_triggered, "GunsmokeVFX marks is_triggered after trigger()")
	check.call(vfx.get_fade_alpha() > 0.0, "GunsmokeVFX fade alpha is positive right after trigger()")
	var core_smoke := vfx.get_node_or_null("CoreSmokeParticles") as CPUParticles3D
	check.call(core_smoke != null and core_smoke.emitting, "GunsmokeVFX emits CoreSmokeParticles after trigger()")

	await tree.create_timer(0.14).timeout
	await tree.process_frame
	check.call(not is_instance_valid(vfx), "GunsmokeVFX auto-frees after lifetime")

	container.queue_free()
	await tree.process_frame


func test_muzzle_flash_and_impact_vfx_enhanced_and_compatible(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var muzzle_packed := ResourceLoader.load(MUZZLE_FLASH_SCENE_PATH) as PackedScene
	var impact_packed := ResourceLoader.load(IMPACT_VFX_SCENE_PATH) as PackedScene
	check.call(muzzle_packed != null, "MuzzleFlashVFX.tscn loads")
	check.call(impact_packed != null, "ImpactVFX.tscn loads")
	if muzzle_packed == null or impact_packed == null:
		return

	var container := Node3D.new()
	container.name = "Phase5EnhancedVfxTestContainer"
	tree.root.add_child(container)

	var muzzle := muzzle_packed.instantiate() as ImpactVFX
	var impact := impact_packed.instantiate() as ImpactVFX
	check.call(muzzle != null, "MuzzleFlashVFX instantiates as ImpactVFX")
	check.call(impact != null, "ImpactVFX instantiates as ImpactVFX")
	if muzzle == null or impact == null:
		container.queue_free()
		await tree.process_frame
		return

	muzzle.lifetime = 0.06
	impact.lifetime = 0.06
	container.add_child(muzzle)
	container.add_child(impact)

	impact.configure_surface_normal(Vector3(0.0, 1.0, 0.0))
	muzzle.trigger()
	impact.trigger(Vector3(0.0, 1.0, 0.0))

	check.call(muzzle.get_node_or_null("FlashLight") is OmniLight3D, "MuzzleFlashVFX includes FlashLight")
	check.call(impact.get_node_or_null("DirtPlumeParticles") is CPUParticles3D, "ImpactVFX includes DirtPlumeParticles")
	check.call(impact.get_node_or_null("SparkParticles") is CPUParticles3D, "ImpactVFX includes SparkParticles")
	check.call(impact.get_node_or_null("FlashLight") is OmniLight3D, "ImpactVFX includes FlashLight")

	var smoke := muzzle.get_node_or_null("SmokeParticles") as CPUParticles3D
	var plume := impact.get_node_or_null("DirtPlumeParticles") as CPUParticles3D
	check.call(smoke != null and smoke.emitting, "MuzzleFlashVFX SmokeParticles emitting")
	check.call(plume != null and plume.emitting, "ImpactVFX DirtPlumeParticles emitting")

	await tree.create_timer(0.14).timeout
	await tree.process_frame
	check.call(not is_instance_valid(muzzle), "MuzzleFlashVFX auto-frees after lifetime")
	check.call(not is_instance_valid(impact), "ImpactVFX auto-frees after lifetime")

	container.queue_free()
	await tree.process_frame
