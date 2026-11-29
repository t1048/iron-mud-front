extends RefCounted

const MAP_SCENE_PATH := "res://scenes/maps/IndustrialRuinsMap.tscn"
const RELAY_PLANT_SCENE_PATH := "res://scenes/battlefield/RelayPlant.tscn"
const BASE_CORE_SCENE_PATH := "res://scenes/battlefield/BaseCore.tscn"
const SUPPLY_ZONE_SCENE_PATH := "res://scenes/battlefield/SupplyRepairZone.tscn"
const CONCRETE_SHADER_PATH := "res://assets/shaders/battlefield_concrete.gdshader"

const EXPECTED_ENV_TEXTURES := [
	"res://assets/textures/env_concrete_wall.png",
	"res://assets/textures/env_mud_asphalt.png",
	"res://assets/textures/env_rusted_container.png",
	"res://assets/textures/env_steel_girder.png",
	"res://assets/textures/env_sandbag.png",
	"res://assets/textures/env_hazard_stripe.png",
]


func _count_mesh_instances(root: Node) -> int:
	var count: int = 1 if root is MeshInstance3D else 0
	for child in root.get_children():
		count += _count_mesh_instances(child)
	return count


func test_map_environment_details_and_lighting(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAP_SCENE_PATH) as PackedScene
	check.call(packed != null, "IndustrialRuinsMap.tscn loads")
	if packed == null:
		return

	var map := packed.instantiate() as IndustrialRuinsMap
	check.call(map != null, "IndustrialRuinsMap instantiates")
	if map == null:
		return

	tree.root.add_child(map)
	await tree.process_frame

	var details := map.get_node_or_null("EnvironmentDetails") as Node3D
	check.call(details != null, "Map creates EnvironmentDetails root node")
	if details != null:
		for group_name in [
			"RuinArchitecture",
			"BaseFortifications",
			"ContainerDetails",
			"SandbagDetails",
			"OverpassAndGantryDetails",
			"IndustrialSkyline",
			"BattlefieldProps",
		]:
			var grp := details.get_node_or_null(group_name) as Node3D
			check.call(grp != null and grp.get_child_count() > 0, "EnvironmentDetails has non-empty %s" % group_name)

		var detail_meshes: int = _count_mesh_instances(details)
		check.call(detail_meshes >= 150, "EnvironmentDetails contains rich detail meshes (>= 150, got %d)" % detail_meshes)

		var skyline := details.get_node_or_null("IndustrialSkyline") as Node3D
		if skyline != null:
			check.call(skyline.get_node_or_null("SmokestackNW") != null, "IndustrialSkyline includes factory smokestacks")
			check.call(skyline.get_node_or_null("StorageTankW1") != null, "IndustrialSkyline includes industrial storage tanks")

		var props := details.get_node_or_null("BattlefieldProps") as Node3D
		if props != null:
			check.call(props.get_node_or_null("OilDrumCluster_0") != null, "BattlefieldProps includes oil drum clusters")
			check.call(props.get_node_or_null("ConcreteBarrier_0") != null, "BattlefieldProps includes concrete jersey barriers")
			check.call(props.get_node_or_null("WarningSign_0") != null, "BattlefieldProps includes warning signs")

	var world_env := map.get_node_or_null("WorldEnvironment") as WorldEnvironment
	check.call(world_env != null and world_env.environment != null, "WorldEnvironment is configured")
	if world_env != null and world_env.environment != null:
		check.call(world_env.environment.fog_enabled, "Atmospheric fog is enabled")
		check.call(world_env.environment.ssao_enabled, "SSAO is enabled for crevice contact shadows")
		check.call(world_env.environment.glow_enabled, "Glow is enabled for industrial lamps and beacons")

	check.call(map.get_node_or_null("FillLight3D") is DirectionalLight3D, "Map has overcast FillLight3D")

	map.queue_free()
	await tree.process_frame


func test_battlefield_facilities_have_industrial_details(check: Callable) -> void:
	var plant_packed := ResourceLoader.load(RELAY_PLANT_SCENE_PATH) as PackedScene
	var core_packed := ResourceLoader.load(BASE_CORE_SCENE_PATH) as PackedScene
	var supply_packed := ResourceLoader.load(SUPPLY_ZONE_SCENE_PATH) as PackedScene
	check.call(plant_packed != null and core_packed != null and supply_packed != null, "All 3 battlefield facility scenes load")
	if plant_packed == null or core_packed == null or supply_packed == null:
		return

	var plant := plant_packed.instantiate() as Node3D
	var plant_details := plant.get_node_or_null("IndustrialDetails") as Node3D
	check.call(plant_details != null and plant_details.get_child_count() >= 10, "RelayPlant has IndustrialDetails (>= 10 parts)")
	if plant_details != null:
		check.call(plant_details.get_node_or_null("GeneratorUnit") != null, "RelayPlant includes GeneratorUnit")
		check.call(plant_details.get_node_or_null("RadarDish") != null, "RelayPlant includes RadarDish")
		check.call(plant_details.get_node_or_null("BollardNE") != null, "RelayPlant includes warning bollards")
	plant.free()

	var core := core_packed.instantiate() as Node3D
	var core_details := core.get_node_or_null("IndustrialDetails") as Node3D
	check.call(core_details != null and core_details.get_child_count() >= 10, "BaseCore has IndustrialDetails (>= 10 parts)")
	if core_details != null:
		check.call(core_details.get_node_or_null("ContainmentRingMid") != null, "BaseCore includes ContainmentRingMid")
		check.call(core_details.get_node_or_null("CoolantPipeN") != null, "BaseCore includes CoolantPipeN")
		check.call(core_details.get_node_or_null("CommsMast") != null, "BaseCore includes CommsMast")
	core.free()

	var supply := supply_packed.instantiate() as Node3D
	var supply_details := supply.get_node_or_null("IndustrialDetails") as Node3D
	check.call(supply_details != null and supply_details.get_child_count() >= 8, "SupplyRepairZone has IndustrialDetails (>= 8 parts)")
	if supply_details != null:
		check.call(supply_details.get_node_or_null("RepairGantryBeam") != null, "SupplyRepairZone includes RepairGantryBeam")
		check.call(supply_details.get_node_or_null("AmmoSupplyRack") != null, "SupplyRepairZone includes AmmoSupplyRack")
		check.call(supply_details.get_node_or_null("ServiceLight") is OmniLight3D, "SupplyRepairZone includes ServiceLight")
	supply.free()


func test_concrete_shader_triplanar_texture_uniforms(check: Callable) -> void:
	var shader := ResourceLoader.load(CONCRETE_SHADER_PATH) as Shader
	check.call(shader != null, "battlefield_concrete.gdshader loads")
	if shader == null:
		return

	check.call(shader.code.contains("uniform sampler2D albedo_tex"), "Shader declares albedo_tex sampler2D")
	check.call(shader.code.contains("uniform bool use_albedo_tex"), "Shader declares use_albedo_tex flag")
	check.call(shader.code.contains("uniform float tex_scale"), "Shader declares tex_scale uniform")

	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.5, 0.5, 0.5, 1.0))
	var dummy_tex := ImageTexture.create_from_image(img)

	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("albedo_tex", dummy_tex)
	mat.set_shader_parameter("use_albedo_tex", true)
	mat.set_shader_parameter("tex_scale", 0.25)

	check.call(mat.get_shader_parameter("albedo_tex") == dummy_tex, "ShaderMaterial accepts Texture2D for albedo_tex")
	check.call(bool(mat.get_shader_parameter("use_albedo_tex")), "ShaderMaterial stores use_albedo_tex = true")


func test_map_texture_application_and_fallback(check: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := ResourceLoader.load(MAP_SCENE_PATH) as PackedScene
	check.call(packed != null, "IndustrialRuinsMap.tscn loads for texture test")
	if packed == null:
		return

	var map := packed.instantiate() as IndustrialRuinsMap
	tree.root.add_child(map)
	await tree.process_frame

	var report: Dictionary = map.get_applied_texture_report()
	check.call(int(report.get("total_mesh_count", 0)) >= 200, "Map has >= 200 total meshes (got %d)" % int(report.get("total_mesh_count", 0)))

	var existing_tex_count: int = 0
	for tex_path in EXPECTED_ENV_TEXTURES:
		if ResourceLoader.exists(tex_path):
			existing_tex_count += 1

	var loaded_count: int = int(report.get("loaded_count", 0))
	check.call(
		loaded_count == existing_tex_count,
		"Map loaded all available env textures (%d/%d)" % [loaded_count, existing_tex_count]
	)

	if existing_tex_count == EXPECTED_ENV_TEXTURES.size():
		var textured_meshes: int = int(report.get("textured_mesh_count", 0))
		check.call(
			textured_meshes >= 100,
			"All 6 env textures present -> >= 100 meshes have applied textures (got %d)" % textured_meshes
		)
		var ground_mesh := map.get_node_or_null("Ground/MeshInstance3D") as MeshInstance3D
		if ground_mesh != null:
			var gmat := ground_mesh.get_active_material(0) as ShaderMaterial
			check.call(
				gmat != null and bool(gmat.get_shader_parameter("use_albedo_tex")) and gmat.get_shader_parameter("albedo_tex") != null,
				"Ground ShaderMaterial has env_mud_asphalt texture enabled"
			)
		var container_mesh := map.get_node_or_null("CenterLane/ContainerNW/MeshInstance3D") as MeshInstance3D
		if container_mesh != null:
			var cmat := container_mesh.get_active_material(0) as StandardMaterial3D
			check.call(
				cmat != null and cmat.albedo_texture != null and cmat.uv1_triplanar,
				"Container StandardMaterial3D has env_rusted_container texture with triplanar UV"
			)

	map.queue_free()
	await tree.process_frame
