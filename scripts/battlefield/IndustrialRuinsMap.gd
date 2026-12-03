class_name IndustrialRuinsMap
extends Node3D

const MAP_MIN_XZ := Vector2(-92.0, -184.0)
const MAP_MAX_XZ := Vector2(50.0, 184.0)

const BEND_HALF_ANGLE_DEG := 15.0
const BEND_COS := 0.9659258262890683
const BEND_SIN := 0.25881904510252074

const FALLBACK_FRIENDLY_SPAWN := Vector3(-38.0464, 1.5, 141.9911)
const FALLBACK_ENEMY_SPAWN := Vector3(-38.0464, 1.5, -141.9911)
const FALLBACK_FRIENDLY_CORE := Vector3(-42.4463, 4.6, 158.4118)
const FALLBACK_ENEMY_CORE := Vector3(-42.4463, 4.6, -158.4118)
const FALLBACK_PLANT_A := Vector3(-19.6702, 0.0, 73.4104)
const FALLBACK_PLANT_B := Vector3(0.0, 0.0, 0.0)
const FALLBACK_PLANT_C := Vector3(-19.6702, 0.0, -73.4104)

const ENV_TEXTURE_PATHS := {
	"concrete": "res://assets/textures/env_concrete_wall.png",
	"mud_asphalt": "res://assets/textures/env_mud_asphalt.png",
	"rusted_container": "res://assets/textures/env_rusted_container.png",
	"steel_girder": "res://assets/textures/env_steel_girder.png",
	"sandbag": "res://assets/textures/env_sandbag.png",
	"hazard_stripe": "res://assets/textures/env_hazard_stripe.png",
}

@onready var friendly_base_spawn: Marker3D = get_node_or_null("Anchors/FriendlyBaseSpawn") as Marker3D
@onready var enemy_base_spawn: Marker3D = get_node_or_null("Anchors/EnemyBaseSpawn") as Marker3D
@onready var friendly_core_anchor: Marker3D = get_node_or_null("Anchors/FriendlyCoreAnchor") as Marker3D
@onready var enemy_core_anchor: Marker3D = get_node_or_null("Anchors/EnemyCoreAnchor") as Marker3D
@onready var plant_a_anchor: Marker3D = get_node_or_null("Anchors/PlantAAnchor") as Marker3D
@onready var plant_b_anchor: Marker3D = get_node_or_null("Anchors/PlantBAnchor") as Marker3D
@onready var plant_c_anchor: Marker3D = get_node_or_null("Anchors/PlantCAnchor") as Marker3D
@onready var navigation_region: NavigationRegion3D = get_node_or_null("NavigationRegion3D") as NavigationRegion3D
@onready var nav_graph: TacticalNavGraph = get_node_or_null("TacticalNavGraph") as TacticalNavGraph

var _detail_materials: Dictionary = {}
var _loaded_textures: Dictionary = {}
var _details_built: bool = false


func _ready() -> void:
	ensure_environment_details()
	apply_environment_textures()


func get_map_bounds() -> Dictionary:
	return {
		"min_xz": MAP_MIN_XZ,
		"max_xz": MAP_MAX_XZ,
	}


func get_spawn_transform() -> Transform3D:
	return get_base_spawn_transform(0)


func get_base_spawn_transform(team_id: int) -> Transform3D:
	var marker: Marker3D = _get_anchor("Anchors/FriendlyBaseSpawn") if team_id == 0 else _get_anchor("Anchors/EnemyBaseSpawn")
	if marker != null:
		return _node_map_transform(marker)
	if team_id == 0:
		return Transform3D(Basis(Vector3.UP, deg_to_rad(-BEND_HALF_ANGLE_DEG)), FALLBACK_FRIENDLY_SPAWN)
	return Transform3D(Basis(Vector3.UP, deg_to_rad(BEND_HALF_ANGLE_DEG + 180.0)), FALLBACK_ENEMY_SPAWN)


func get_core_transform(team_id: int) -> Transform3D:
	var marker: Marker3D = _get_anchor("Anchors/FriendlyCoreAnchor") if team_id == 0 else _get_anchor("Anchors/EnemyCoreAnchor")
	if marker != null:
		return _node_map_transform(marker)
	if team_id == 0:
		return Transform3D(Basis(Vector3.UP, deg_to_rad(-BEND_HALF_ANGLE_DEG)), FALLBACK_FRIENDLY_CORE)
	return Transform3D(Basis(Vector3.UP, deg_to_rad(BEND_HALF_ANGLE_DEG + 180.0)), FALLBACK_ENEMY_CORE)


func get_plant_transforms() -> Dictionary:
	var marker_a: Marker3D = _get_anchor("Anchors/PlantAAnchor")
	var marker_b: Marker3D = _get_anchor("Anchors/PlantBAnchor")
	var marker_c: Marker3D = _get_anchor("Anchors/PlantCAnchor")
	return {
		"A": _node_map_transform(marker_a) if marker_a != null else Transform3D(Basis.IDENTITY, FALLBACK_PLANT_A),
		"B": _node_map_transform(marker_b) if marker_b != null else Transform3D(Basis.IDENTITY, FALLBACK_PLANT_B),
		"C": _node_map_transform(marker_c) if marker_c != null else Transform3D(Basis.IDENTITY, FALLBACK_PLANT_C),
	}


func get_supply_repair_zones() -> Array[Node]:
	var result: Array[Node] = []
	_collect_supply_zones(self, result)
	return result


func get_primary_supply_zone(team_id: int = 0) -> Node:
	var zones: Array[Node] = get_supply_repair_zones()
	for zone in zones:
		if "team_id" in zone and int(zone.get("team_id")) == team_id:
			return zone
	if not zones.is_empty():
		return zones[0]
	return null


func get_minimap_obstacles() -> Array[Rect2]:
	var result: Array[Rect2] = []
	_collect_minimap_obstacles(self, result)
	return result


func get_relay_plants() -> Array[RelayPlant]:
	var result: Array[RelayPlant] = []
	_collect_relay_plants(self, result)
	result.sort_custom(func(a: RelayPlant, b: RelayPlant) -> bool:
		return a.plant_id < b.plant_id
	)
	return result


func get_plant_supply_stations() -> Array[PlantSupplyStation]:
	var result: Array[PlantSupplyStation] = []
	_collect_plant_supply_stations(self, result)
	return result


func get_base_core(team_id: int) -> BaseCore:
	var cores: Array[BaseCore] = []
	_collect_base_cores(self, cores)
	for core in cores:
		if core.team_id == team_id:
			return core
	return null


func get_defense_turrets(team_id_filter: int = -1) -> Array[DefenseTurret]:
	var result: Array[DefenseTurret] = []
	_collect_defense_turrets(self, result, team_id_filter)
	return result


func get_destructible_barricades() -> Array[DestructibleBarricade]:
	var result: Array[DestructibleBarricade] = []
	_collect_destructible_barricades(self, result)
	return result


func reset_barricades() -> void:
	for barricade in get_destructible_barricades():
		if barricade != null and is_instance_valid(barricade):
			barricade.reset_barricade()


func get_nav_graph() -> TacticalNavGraph:
	var graph: TacticalNavGraph = nav_graph if nav_graph != null else get_node_or_null("TacticalNavGraph") as TacticalNavGraph
	if graph != null and graph.get_waypoint_count() == 0 and graph.auto_build_default:
		if not graph.build_from_map(self):
			graph.build_default_industrial_ruins_graph()
	return graph


func get_navigation_region() -> NavigationRegion3D:
	return navigation_region if navigation_region != null else get_node_or_null("NavigationRegion3D") as NavigationRegion3D


func ensure_environment_details() -> void:
	if _details_built or get_node_or_null("EnvironmentDetails") != null:
		_details_built = true
		return
	_details_built = true
	_ensure_detail_materials()

	var details_root := Node3D.new()
	details_root.name = "EnvironmentDetails"
	add_child(details_root)

	var ruins_group := Node3D.new()
	ruins_group.name = "RuinArchitecture"
	details_root.add_child(ruins_group)
	_build_ruin_architecture(ruins_group)

	var bases_group := Node3D.new()
	bases_group.name = "BaseFortifications"
	details_root.add_child(bases_group)
	_build_base_fortifications(bases_group)

	var containers_group := Node3D.new()
	containers_group.name = "ContainerDetails"
	details_root.add_child(containers_group)
	_build_container_details(containers_group)

	var sandbags_group := Node3D.new()
	sandbags_group.name = "SandbagDetails"
	details_root.add_child(sandbags_group)
	_build_sandbag_details(sandbags_group)

	var overpass_group := Node3D.new()
	overpass_group.name = "OverpassAndGantryDetails"
	details_root.add_child(overpass_group)
	_build_overpass_and_gantry_details(overpass_group)

	var skyline_group := Node3D.new()
	skyline_group.name = "IndustrialSkyline"
	details_root.add_child(skyline_group)
	_build_industrial_skyline(skyline_group)

	var props_group := Node3D.new()
	props_group.name = "BattlefieldProps"
	details_root.add_child(props_group)
	_build_battlefield_props(props_group)


func apply_environment_textures() -> Dictionary:
	_ensure_detail_materials()
	_loaded_textures.clear()

	for key in ENV_TEXTURE_PATHS.keys():
		var path: String = String(ENV_TEXTURE_PATHS[key])
		if ResourceLoader.exists(path):
			var loaded: Resource = ResourceLoader.load(path)
			if loaded is Texture2D:
				_loaded_textures[key] = loaded as Texture2D

	var applied_materials: Dictionary = {}
	_apply_textures_recursive(self, applied_materials)
	return get_applied_texture_report()


func get_applied_texture_report() -> Dictionary:
	var available: Array[String] = []
	for key in _loaded_textures.keys():
		available.append(String(key))
	available.sort()

	var textured_mesh_count: int = 0
	var total_mesh_count: int = 0
	var stats := {"textured": 0, "total": 0}
	_count_textured_meshes(self, stats)
	textured_mesh_count = int(stats["textured"])
	total_mesh_count = int(stats["total"])

	return {
		"loaded_textures": available,
		"loaded_count": available.size(),
		"expected_count": ENV_TEXTURE_PATHS.size(),
		"textured_mesh_count": textured_mesh_count,
		"total_mesh_count": total_mesh_count,
	}


func _ensure_detail_materials() -> void:
	if not _detail_materials.is_empty():
		return

	_detail_materials["concrete"] = _make_std_material(
		"mat_env_concrete", Color(0.56, 0.55, 0.50, 1.0), 0.92, 0.05, 0.25
	)
	_detail_materials["concrete_dark"] = _make_std_material(
		"mat_env_concrete_dark", Color(0.42, 0.42, 0.39, 1.0), 0.94, 0.06, 0.22
	)
	_detail_materials["steel"] = _make_std_material(
		"mat_env_steel", Color(0.62, 0.65, 0.68, 1.0), 0.62, 0.58, 0.42
	)
	_detail_materials["steel_dark"] = _make_std_material(
		"mat_env_steel", Color(0.32, 0.34, 0.36, 1.0), 0.68, 0.62, 0.45
	)
	_detail_materials["rust"] = _make_std_material(
		"mat_env_rust", Color(0.76, 0.56, 0.44, 1.0), 0.84, 0.32, 0.36
	)
	_detail_materials["olive"] = _make_std_material(
		"mat_env_container_olive", Color(0.52, 0.58, 0.42, 1.0), 0.82, 0.24, 0.38
	)
	_detail_materials["sandbag"] = _make_std_material(
		"mat_env_sandbag", Color(0.78, 0.72, 0.60, 1.0), 0.96, 0.0, 0.65
	)
	_detail_materials["hazard"] = _make_std_material(
		"mat_env_hazard", Color(0.88, 0.68, 0.16, 1.0), 0.72, 0.12, 0.65
	)

	var window_void := StandardMaterial3D.new()
	window_void.resource_name = "mat_window_void"
	window_void.albedo_color = Color(0.06, 0.07, 0.08, 1.0)
	window_void.roughness = 0.85
	window_void.metallic = 0.1
	_detail_materials["window_void"] = window_void

	var lamp_warm := StandardMaterial3D.new()
	lamp_warm.resource_name = "mat_industrial_lamp"
	lamp_warm.albedo_color = Color(0.98, 0.82, 0.52, 1.0)
	lamp_warm.roughness = 0.3
	lamp_warm.emission_enabled = true
	lamp_warm.emission = Color(0.98, 0.74, 0.36, 1.0)
	lamp_warm.emission_energy_multiplier = 2.2
	_detail_materials["lamp_warm"] = lamp_warm

	var beacon_red := StandardMaterial3D.new()
	beacon_red.resource_name = "mat_warning_beacon_red"
	beacon_red.albedo_color = Color(0.92, 0.18, 0.12, 1.0)
	beacon_red.roughness = 0.3
	beacon_red.emission_enabled = true
	beacon_red.emission = Color(0.95, 0.18, 0.10, 1.0)
	beacon_red.emission_energy_multiplier = 2.6
	_detail_materials["beacon_red"] = beacon_red


func _make_std_material(
	res_name: String,
	albedo: Color,
	rough: float,
	metal: float,
	tri_scale: float
) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.resource_name = res_name
	mat.albedo_color = albedo
	mat.roughness = rough
	mat.metallic = metal
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3(tri_scale, tri_scale, tri_scale)
	return mat


func _apply_textures_recursive(root: Node, applied_materials: Dictionary) -> void:
	if root is MeshInstance3D:
		var mi := root as MeshInstance3D
		var mat: Material = mi.material_override
		if mat == null and mi.mesh != null and mi.mesh.get_surface_count() > 0:
			mat = mi.get_active_material(0)
		if mat != null and not applied_materials.has(mat):
			applied_materials[mat] = true
			_bind_texture_to_material(mat)
	for child in root.get_children():
		_apply_textures_recursive(child, applied_materials)


func _bind_texture_to_material(mat: Material) -> void:
	var rname: String = mat.resource_name
	if rname.is_empty():
		return

	if mat is ShaderMaterial:
		var smat := mat as ShaderMaterial
		var tex_key: String = ""
		if rname == "mat_env_mud" or rname == "mat_env_asphalt":
			tex_key = "mud_asphalt"
		elif rname == "mat_env_concrete" or rname == "mat_env_concrete_dark":
			tex_key = "concrete"
		if not tex_key.is_empty() and _loaded_textures.has(tex_key):
			smat.set_shader_parameter("albedo_tex", _loaded_textures[tex_key])
			smat.set_shader_parameter("use_albedo_tex", true)
		return

	if mat is StandardMaterial3D:
		var std := mat as StandardMaterial3D
		var tex_key: String = ""
		if rname == "mat_env_concrete" or rname == "mat_env_concrete_dark":
			tex_key = "concrete"
		elif rname == "mat_env_mud" or rname == "mat_env_asphalt":
			tex_key = "mud_asphalt"
		elif rname == "mat_env_container_rust" or rname == "mat_env_container_olive" or rname == "mat_env_rust":
			tex_key = "rusted_container"
		elif rname == "mat_env_steel":
			tex_key = "steel_girder"
		elif rname == "mat_env_sandbag":
			tex_key = "sandbag"
		elif rname == "mat_env_hazard":
			tex_key = "hazard_stripe"

		if not tex_key.is_empty() and _loaded_textures.has(tex_key):
			std.albedo_texture = _loaded_textures[tex_key] as Texture2D
			std.uv1_triplanar = true
			std.uv1_world_triplanar = true
			if rname == "mat_env_hazard":
				std.albedo_color = Color(0.95, 0.92, 0.85, 1.0)
			elif rname == "mat_env_container_rust":
				std.albedo_color = Color(0.95, 0.88, 0.84, 1.0)
			elif rname == "mat_env_container_olive":
				std.albedo_color = Color(0.68, 0.78, 0.58, 1.0)
			elif rname == "mat_env_sandbag":
				std.albedo_color = Color(0.94, 0.90, 0.82, 1.0)
			elif rname == "mat_env_steel":
				std.albedo_color = Color(0.86, 0.88, 0.90, 1.0)


func _count_textured_meshes(root: Node, stats: Dictionary) -> void:
	if root is MeshInstance3D:
		stats["total"] = int(stats["total"]) + 1
		var mi := root as MeshInstance3D
		var mat: Material = mi.material_override
		if mat == null and mi.mesh != null and mi.mesh.get_surface_count() > 0:
			mat = mi.get_active_material(0)
		if mat is ShaderMaterial:
			var smat := mat as ShaderMaterial
			if bool(smat.get_shader_parameter("use_albedo_tex")) and smat.get_shader_parameter("albedo_tex") != null:
				stats["textured"] = int(stats["textured"]) + 1
		elif mat is StandardMaterial3D:
			if (mat as StandardMaterial3D).albedo_texture != null:
				stats["textured"] = int(stats["textured"]) + 1
	for child in root.get_children():
		_count_textured_meshes(child, stats)


func _add_box(
	parent: Node3D,
	node_name: String,
	pos: Vector3,
	size: Vector3,
	mat_key: String,
	rot_deg: Vector3 = Vector3.ZERO
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = _detail_materials[mat_key] as Material
	mi.mesh = mesh
	mi.position = pos
	if rot_deg != Vector3.ZERO:
		mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


func _add_cyl(
	parent: Node3D,
	node_name: String,
	pos: Vector3,
	radius_top: float,
	radius_bottom: float,
	height: float,
	mat_key: String,
	segments: int = 10,
	rot_deg: Vector3 = Vector3.ZERO
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius_top
	mesh.bottom_radius = radius_bottom
	mesh.height = height
	mesh.radial_segments = segments
	mesh.material = _detail_materials[mat_key] as Material
	mi.mesh = mesh
	mi.position = pos
	if rot_deg != Vector3.ZERO:
		mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


func _south_pos(u: float, y: float, s: float) -> Vector3:
	return Vector3(u * BEND_COS - s * BEND_SIN, y, u * BEND_SIN + s * BEND_COS)


func _north_pos(u: float, y: float, t: float) -> Vector3:
	return Vector3(u * BEND_COS - t * BEND_SIN, y, -(u * BEND_SIN + t * BEND_COS))


func _build_ruin_architecture(parent: Node3D) -> void:
	var building_paths: Array[String] = [
		"WestLane/RuinOuterNorth",
		"WestLane/RuinOuterMid",
		"WestLane/RuinOuterSouth",
		"WestLane/AlleyBlockNorth",
		"WestLane/AlleyBlockSouth",
		"LaneDividers/DividerWC_North",
		"LaneDividers/DividerWC_NorthFar",
		"LaneDividers/DividerWC_Center",
		"LaneDividers/DividerWC_South",
		"LaneDividers/DividerWC_SouthFar",
		"LaneDividers/DividerCE_North",
		"LaneDividers/DividerCE_NorthFar",
		"LaneDividers/DividerCE_Center",
		"LaneDividers/DividerCE_South",
		"LaneDividers/DividerCE_SouthFar",
	]

	for idx in range(building_paths.size()):
		var body := get_node_or_null(building_paths[idx]) as StaticBody3D
		if body == null:
			continue
		var box_size: Vector3 = _get_static_body_box_size(body)
		if box_size == Vector3.ZERO:
			continue
		var holder := Node3D.new()
		holder.name = body.name + "_Details"
		holder.transform = _node_map_transform(body)
		parent.add_child(holder)

		var hx: float = box_size.x * 0.5
		var hy: float = box_size.y * 0.5
		var hz: float = box_size.z * 0.5

		# Corner concrete pilasters
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				_add_box(
					holder,
					"Pilaster_%d_%d" % [int(sx), int(sz)],
					Vector3(sx * (hx - 0.15), 0.0, sz * (hz - 0.15)),
					Vector3(0.65, box_size.y + 0.2, 0.65),
					"concrete_dark"
				)

		# Recessed dark industrial window bays + lintels on +/-X faces
		var z_slots: int = maxi(1, int(floor((box_size.z - 2.4) / 3.8)))
		var y_rows: int = 2 if box_size.y >= 7.5 else 1
		for row in range(y_rows):
			var wy: float = -hy + 2.6 + float(row) * 3.1
			if wy + 1.1 > hy - 0.4:
				continue
			for col in range(z_slots):
				var frac: float = 0.0 if z_slots == 1 else (float(col) / float(z_slots - 1) - 0.5)
				var wz: float = frac * (box_size.z - 4.2)
				for side in [-1.0, 1.0]:
					_add_box(
						holder,
						"Window_%d_%d_%d" % [int(side), row, col],
						Vector3(side * (hx + 0.04), wy, wz),
						Vector3(0.12, 1.65, 2.0),
						"window_void"
					)
					_add_box(
						holder,
						"Lintel_%d_%d_%d" % [int(side), row, col],
						Vector3(side * (hx + 0.12), wy + 0.94, wz),
						Vector3(0.32, 0.24, 2.45),
						"concrete"
					)
					_add_box(
						holder,
						"Sill_%d_%d_%d" % [int(side), row, col],
						Vector3(side * (hx + 0.10), wy - 0.92, wz),
						Vector3(0.28, 0.20, 2.35),
						"concrete_dark"
					)

		# Broken rooftop parapet walls
		_add_box(
			holder,
			"ParapetNorth",
			Vector3(0.0, hy + 0.45, -hz + 0.25),
			Vector3(box_size.x * 0.72, 0.9, 0.5),
			"concrete"
		)
		_add_box(
			holder,
			"ParapetSouth",
			Vector3(-hx * 0.2, hy + 0.35, hz - 0.25),
			Vector3(box_size.x * 0.58, 0.7, 0.5),
			"concrete_dark"
		)

		# Exposed bent rebar rods sticking out of broken corners
		for r_idx in range(3):
			var rx: float = hx - 0.4 - float(r_idx) * 0.35
			_add_cyl(
				holder,
				"Rebar_%d" % r_idx,
				Vector3(rx, hy + 0.85, -hz + 0.3),
				0.045,
				0.045,
				1.35 + float(r_idx) * 0.2,
				"rust",
				6,
				Vector3(12.0 * float(r_idx - 1), 0.0, -18.0 + float(r_idx) * 14.0)
			)

		# Rooftop industrial pipe run + HVAC / vent housing
		_add_cyl(
			holder,
			"RoofPipeMain",
			Vector3(-hx * 0.35, hy + 0.42, 0.0),
			0.24,
			0.24,
			box_size.z * 0.78,
			"steel",
			8,
			Vector3(90.0, 0.0, 0.0)
		)
		_add_box(
			holder,
			"RoofVentUnit",
			Vector3(hx * 0.22, hy + 0.65, hz * 0.25 if idx % 2 == 0 else -hz * 0.25),
			Vector3(2.1, 1.3, 2.4),
			"steel_dark"
		)
		if box_size.x >= 8.0:
			_add_cyl(
				holder,
				"RoofWaterTank",
				Vector3(-hx * 0.15, hy + 1.35, -hz * 0.25),
				1.25,
				1.25,
				2.5,
				"rust",
				10
			)

	# Broken alley walls: exposed rebar & rubble lip
	for wall_path in [
		"WestLane/AlleyWallNorthWest",
		"WestLane/AlleyWallSouthEast",
		"WestLane/AlleyWallNorthMid",
		"WestLane/AlleyWallSouthMid",
	]:
		var wall := get_node_or_null(wall_path) as StaticBody3D
		if wall == null:
			continue
		var holder := Node3D.new()
		holder.name = wall.name + "_Details"
		holder.transform = _node_map_transform(wall)
		parent.add_child(holder)
		_add_box(holder, "BrokenCapLeft", Vector3(-2.6, 2.38, 0.0), Vector3(3.8, 0.42, 1.72), "concrete_dark")
		_add_box(holder, "BrokenCapRight", Vector3(2.9, 2.32, 0.0), Vector3(2.8, 0.32, 1.68), "concrete")
		for r_i in range(4):
			_add_cyl(
				holder,
				"WallRebar_%d" % r_i,
				Vector3(-1.2 + float(r_i) * 0.8, 2.65, 0.0),
				0.04,
				0.04,
				1.1,
				"rust",
				6,
				Vector3(0.0, 0.0, -16.0 + float(r_i) * 11.0)
			)


func _build_base_fortifications(parent: Node3D) -> void:
	var blast_names: Array[String] = [
		"FriendlyBlastWestOuter",
		"FriendlyBlastWestMid",
		"FriendlyBlastEastMid",
		"FriendlyBlastEastOuter",
		"EnemyBlastWestOuter",
		"EnemyBlastWestMid",
		"EnemyBlastEastMid",
		"EnemyBlastEastOuter",
	]

	for bname in blast_names:
		var body := get_node_or_null("Bases/" + bname) as StaticBody3D
		if body == null:
			continue
		var box_size: Vector3 = _get_static_body_box_size(body)
		if box_size == Vector3.ZERO:
			continue
		var holder := Node3D.new()
		holder.name = bname + "_Details"
		holder.transform = _node_map_transform(body)
		parent.add_child(holder)

		var hx: float = box_size.x * 0.5
		var hy: float = box_size.y * 0.5
		var hz: float = box_size.z * 0.5

		# Hazard stripe bands on both gate-facing ends
		_add_box(holder, "HazardBandW", Vector3(-hx + 0.45, -hy + 1.2, 0.0), Vector3(0.96, 1.8, box_size.z + 0.14), "hazard")
		_add_box(holder, "HazardBandE", Vector3(hx - 0.45, -hy + 1.2, 0.0), Vector3(0.96, 1.8, box_size.z + 0.14), "hazard")

		# Concrete sloped buttress ribs along front/back
		var rib_count: int = 3 if box_size.x < 24.0 else 5
		for i in range(rib_count):
			var frac: float = float(i) / float(rib_count - 1) - 0.5
			var rx: float = frac * (box_size.x - 4.0)
			for sz in [-1.0, 1.0]:
				_add_box(
					holder,
					"Buttress_%d_%d" % [i, int(sz)],
					Vector3(rx, -0.7, sz * (hz + 0.35)),
					Vector3(0.85, box_size.y * 0.72, 0.8),
					"concrete_dark",
					Vector3(sz * -14.0, 0.0, 0.0)
				)

		# Top steel handrail
		_add_box(holder, "TopRail", Vector3(0.0, hy + 0.72, 0.0), Vector3(box_size.x - 0.6, 0.14, 0.14), "steel")
		for p_i in range(rib_count):
			var p_frac: float = float(p_i) / float(rib_count - 1) - 0.5
			var px: float = p_frac * (box_size.x - 1.4)
			_add_box(holder, "RailPost_%d" % p_i, Vector3(px, hy + 0.38, 0.0), Vector3(0.14, 0.76, 0.14), "steel_dark")

	# Base Gate Floodlight Towers (framing Center Gate South and North along bent base blast walls at s=136)
	var gate_tower_specs: Array[Dictionary] = [
		{"pos": _south_pos(-8.5, 0.0, 136.0), "yaw": -BEND_HALF_ANGLE_DEG, "light": true},
		{"pos": _south_pos(8.5, 0.0, 136.0), "yaw": -BEND_HALF_ANGLE_DEG, "light": false},
		{"pos": _north_pos(-8.5, 0.0, 136.0), "yaw": BEND_HALF_ANGLE_DEG, "light": true},
		{"pos": _north_pos(8.5, 0.0, 136.0), "yaw": BEND_HALF_ANGLE_DEG, "light": false},
	]
	for idx in range(gate_tower_specs.size()):
		var tspec: Dictionary = gate_tower_specs[idx]
		var tower := Node3D.new()
		tower.name = "GateFloodlightTower_%d" % idx
		tower.position = tspec["pos"] as Vector3
		tower.rotation_degrees = Vector3(0.0, float(tspec["yaw"]), 0.0)
		parent.add_child(tower)
		_add_cyl(tower, "Mast", Vector3(0.0, 5.2, 0.0), 0.18, 0.28, 10.4, "steel", 8)
		_add_box(tower, "LampBar", Vector3(0.0, 10.2, 0.0), Vector3(1.8, 0.35, 0.55), "steel_dark")
		_add_box(tower, "LampGlow", Vector3(0.0, 10.0, 0.0), Vector3(1.5, 0.18, 0.45), "lamp_warm")
		if bool(tspec["light"]):
			var light := OmniLight3D.new()
			light.name = "GateLight"
			light.position = Vector3(8.5, 9.2, 0.0)
			light.light_color = Color(0.98, 0.78, 0.48, 1.0)
			light.light_energy = 2.2
			light.omni_range = 24.0
			tower.add_child(light)

	# Cylindrical Core Fortresses & Elevated Pedestals details
	for fort_name in ["FriendlyCoreFortress", "EnemyCoreFortress"]:
		var fort := get_node_or_null("Bases/" + fort_name) as Node3D
		if fort == null:
			continue
		var fholder := Node3D.new()
		fholder.name = fort_name + "_Details"
		fholder.transform = _node_map_transform(fort)
		parent.add_child(fholder)

		# Exterior steel reinforcing ribs on solid wall segments (skip gate segments 0, 7, 8, 15)
		for k in range(16):
			if k == 0 or k == 7 or k == 8 or k == 15:
				continue
			var deg: float = 11.25 + float(k) * 22.5
			var rad: float = deg_to_rad(deg)
			var rx: float = 11.55 * cos(rad)
			var rz: float = 11.55 * sin(rad)
			_add_box(
				fholder,
				"ExtRib_%02d" % k,
				Vector3(rx, 6.0, rz),
				Vector3(0.45, 11.6, 0.55),
				"steel_dark",
				Vector3(0.0, -deg, 0.0)
			)

		# Hazard stripe warning lintel trims above West (-X) and East (+X) entry gates
		for gx in [-1.0, 1.0]:
			_add_box(
				fholder,
				"GateHazardTrim_%d" % int(gx),
				Vector3(gx * 11.15, 4.82, 0.0),
				Vector3(0.32, 0.44, 7.2),
				"hazard"
			)

		# Interior overhead industrial lamp housings (matching InteriorLightW/E/N/S)
		var lamp_offsets: Array[Vector3] = [
			Vector3(-6.5, 11.35, 0.0),
			Vector3(6.5, 11.35, 0.0),
			Vector3(0.0, 11.35, -6.5),
			Vector3(0.0, 11.35, 6.5),
		]
		for l_i in range(lamp_offsets.size()):
			var lpos: Vector3 = lamp_offsets[l_i]
			_add_box(fholder, "InteriorLampHousing_%d" % l_i, lpos, Vector3(1.6, 0.24, 0.8), "steel_dark")
			_add_box(fholder, "InteriorLampGlow_%d" % l_i, lpos + Vector3(0.0, -0.15, 0.0), Vector3(1.35, 0.10, 0.62), "lamp_warm")

		# Rooftop aircraft warning beacon on the dome crown
		_add_cyl(fholder, "DomeBeaconBase", Vector3(0.0, 14.3, 0.0), 0.55, 0.72, 0.45, "steel_dark", 8)
		_add_cyl(fholder, "DomeBeaconLight", Vector3(0.0, 14.7, 0.0), 0.32, 0.36, 0.42, "beacon_red", 8)

	for ped_name in ["FriendlyCorePedestal", "EnemyCorePedestal"]:
		var ped := get_node_or_null("Bases/" + ped_name) as StaticBody3D
		if ped == null:
			continue
		var pholder := Node3D.new()
		pholder.name = ped_name + "_Details"
		pholder.transform = _node_map_transform(ped)
		parent.add_child(pholder)

		# Hazard trim band around top slab + 4 corner steel struts
		_add_box(pholder, "PedestalHazardBand", Vector3(0.0, 4.4, 0.0), Vector3(6.72, 0.24, 6.72), "hazard")
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				_add_box(
					pholder,
					"PedestalStrut_%d_%d" % [int(sx), int(sz)],
					Vector3(sx * 2.35, 2.1, sz * 2.35),
					Vector3(0.45, 4.2, 0.45),
					"steel"
				)


func _build_container_details(parent: Node3D) -> void:
	var container_paths: Array[String] = [
		"CenterLane/ContainerNW",
		"CenterLane/ContainerNE",
		"CenterLane/ContainerSW",
		"CenterLane/ContainerSE",
		"CenterLane/ContainerMidNorth",
		"CenterLane/ContainerMidSouth",
		"CenterLane/ContainerFarNorth",
		"CenterLane/ContainerFarSouth",
		"CenterLane/ContainerApproachNorth",
		"CenterLane/ContainerApproachSouth",
		"EastLane/EastApproachCoverNorth",
		"EastLane/EastApproachCoverSouth",
	]

	for cpath in container_paths:
		var body := get_node_or_null(cpath) as StaticBody3D
		if body == null:
			continue
		var holder := Node3D.new()
		holder.name = body.name + "_Details"
		holder.transform = _node_map_transform(body)
		parent.add_child(holder)

		# Heavy steel corner posts + top/bottom edge rails
		for sx in [-1.58, 1.58]:
			for sz in [-4.22, 4.22]:
				_add_box(holder, "CornerPost_%d_%d" % [int(signf(sx)), int(signf(sz))], Vector3(sx, 0.0, sz), Vector3(0.22, 3.08, 0.22), "steel_dark")
			_add_box(holder, "TopRail_%d" % int(signf(sx)), Vector3(sx, 1.48, 0.0), Vector3(0.18, 0.18, 8.56), "steel")

		# Corrugated side ribs along Z
		for r_i in range(-3, 4):
			var rz: float = float(r_i) * 1.1
			for sx in [-1.62, 1.62]:
				_add_box(holder, "Rib_%d_%d" % [r_i + 3, int(signf(sx))], Vector3(sx, 0.0, rz), Vector3(0.08, 2.7, 0.22), "steel_dark")

		# Cargo door locking bars at both ends
		for sz in [-4.28, 4.28]:
			_add_cyl(holder, "DoorLockL_%d" % int(signf(sz)), Vector3(-0.55, 0.0, sz), 0.045, 0.045, 2.75, "steel", 6)
			_add_cyl(holder, "DoorLockR_%d" % int(signf(sz)), Vector3(0.55, 0.0, sz), 0.045, 0.045, 2.75, "steel", 6)


func _build_sandbag_details(parent: Node3D) -> void:
	var sandbag_paths: Array[String] = [
		"CenterLane/SandbagNorth",
		"CenterLane/SandbagSouth",
		"CenterLane/SandbagWest",
		"CenterLane/SandbagEast",
	]

	for spath in sandbag_paths:
		var body := get_node_or_null(spath) as StaticBody3D
		if body == null:
			continue
		var holder := Node3D.new()
		holder.name = body.name + "_Details"
		holder.transform = _node_map_transform(body)
		parent.add_child(holder)
		if body.has_method("register_detail_node"):
			body.call("register_detail_node", holder)

		# Staggered top sandbag pillows
		for i in range(8):
			var bx: float = -4.2 + float(i) * 1.2
			var bz: float = 0.12 if i % 2 == 0 else -0.12
			_add_box(
				holder,
				"BagPillow_%d" % i,
				Vector3(bx, 0.96, bz),
				Vector3(1.08, 0.34, 1.15),
				"sandbag",
				Vector3(0.0, 4.0 if i % 2 == 0 else -4.0, 0.0)
			)

		# Support stakes along sides
		for s_i in range(5):
			var sx: float = -4.0 + float(s_i) * 2.0
			_add_cyl(holder, "Stake_%d" % s_i, Vector3(sx, 0.15, 0.86), 0.06, 0.06, 2.1, "steel_dark", 6)


func _build_overpass_and_gantry_details(parent: Node3D) -> void:
	# Diagonal truss bracing and overhead sodium lamps on GantryArchNorth & GantryArchSouth
	for gname in ["GantryArchNorth", "GantryArchSouth"]:
		var gantry := get_node_or_null("EastLane/" + gname) as Node3D
		if gantry == null:
			continue
		var holder := Node3D.new()
		holder.name = gname + "_TrussDetails"
		holder.transform = _node_map_transform(gantry)
		parent.add_child(holder)

		# Upper secondary beam + truss struts
		_add_box(holder, "UpperTrussBeam", Vector3(0.0, 7.6, 0.0), Vector3(12.5, 0.45, 0.55), "steel")
		for i in range(-2, 3):
			var tx: float = float(i) * 2.0
			_add_box(holder, "TrussDiag_%d" % (i + 2), Vector3(tx, 7.0, 0.0), Vector3(0.18, 1.45, 0.18), "steel_dark", Vector3(0.0, 0.0, 32.0 if i % 2 == 0 else -32.0))

		# Corner knee braces
		_add_box(holder, "KneeBraceW", Vector3(-4.8, 5.2, 0.0), Vector3(0.32, 3.0, 0.32), "rust", Vector3(0.0, 0.0, -42.0))
		_add_box(holder, "KneeBraceE", Vector3(4.8, 5.2, 0.0), Vector3(0.32, 3.0, 0.32), "rust", Vector3(0.0, 0.0, 42.0))

		# Hanging industrial sodium lamps
		for lx in [-3.2, 3.2]:
			_add_box(holder, "LampHousing_%d" % int(signf(lx)), Vector3(lx, 5.82, 0.0), Vector3(1.5, 0.28, 0.65), "steel_dark")
			_add_box(holder, "LampLens_%d" % int(signf(lx)), Vector3(lx, 5.66, 0.0), Vector3(1.3, 0.12, 0.52), "lamp_warm")

		var overpass_light := OmniLight3D.new()
		overpass_light.name = "OverpassLight"
		overpass_light.position = Vector3(0.0, 5.2, 0.0)
		overpass_light.light_color = Color(0.98, 0.78, 0.44, 1.0)
		overpass_light.light_energy = 2.0
		overpass_light.omni_range = 20.0
		holder.add_child(overpass_light)

	# Under-deck cross I-beams and pipe conduits (below OverpassDeck at X=30, y=2.65)
	var under := Node3D.new()
	under.name = "OverpassUnderside"
	parent.add_child(under)
	for uz in [-13.0, -6.5, 0.0, 6.5, 13.0]:
		_add_box(under, "CrossGirder_%d" % int(uz + 20.0), Vector3(30.0, 2.55, uz), Vector3(10.8, 0.42, 0.5), "steel")
	for ux in [26.5, 33.5]:
		_add_cyl(under, "UnderPipe_%d" % int(ux), Vector3(ux, 2.32, 0.0), 0.22, 0.22, 30.0, "rust", 8, Vector3(90.0, 0.0, 0.0))

	# Ramp-edge hazard warning bollards (strictly outside 11m ramp width [24.5..35.5]: x=23.8 and x=36.2)
	var ramp_guides := Node3D.new()
	ramp_guides.name = "RampWarningBollards"
	parent.add_child(ramp_guides)
	for rz in [-31.5, 31.5]:
		for rx in [23.8, 36.2]:
			var bname: String = "RampBollard_%d_%d" % [int(rx), int(rz + 40.0)]
			_add_cyl(ramp_guides, bname, Vector3(rx, 0.75, rz), 0.22, 0.26, 1.5, "hazard", 8)
			_add_cyl(ramp_guides, bname + "_Cap", Vector3(rx, 1.56, rz), 0.20, 0.20, 0.16, "lamp_warm", 8)


func _build_industrial_skyline(parent: Node3D) -> void:
	# Towering factory smokestacks outside the 30-deg bent playable perimeter (|u| > 60)
	var stacks: Array[Dictionary] = [
		{"name": "SmokestackNW", "pos": _north_pos(-68.0, 0.0, 148.0), "h": 48.0, "r": 3.4},
		{"name": "SmokestackNE", "pos": _north_pos(68.0, 0.0, 152.0), "h": 52.0, "r": 3.8},
		{"name": "SmokestackSW", "pos": _south_pos(-68.0, 0.0, 148.0), "h": 42.0, "r": 3.1},
		{"name": "SmokestackSE", "pos": _south_pos(68.0, 0.0, 152.0), "h": 46.0, "r": 3.5},
	]
	for spec in stacks:
		var spos: Vector3 = spec["pos"] as Vector3
		var sh: float = float(spec["h"])
		var sr: float = float(spec["r"])
		var stack_root := Node3D.new()
		stack_root.name = String(spec["name"])
		stack_root.position = spos
		parent.add_child(stack_root)

		_add_box(stack_root, "BasePlinth", Vector3(0.0, 3.0, 0.0), Vector3(sr * 3.0, 6.0, sr * 3.0), "concrete_dark")
		_add_cyl(stack_root, "TowerShaft", Vector3(0.0, sh * 0.5, 0.0), sr * 0.62, sr, sh, "concrete", 12)
		_add_cyl(stack_root, "WarningCollar", Vector3(0.0, sh - 6.5, 0.0), sr * 0.72, sr * 0.74, 3.2, "hazard", 12)
		_add_cyl(stack_root, "TopRim", Vector3(0.0, sh + 0.4, 0.0), sr * 0.74, sr * 0.66, 1.0, "steel_dark", 12)
		_add_cyl(stack_root, "AircraftBeacon", Vector3(0.0, sh + 1.25, 0.0), 0.55, 0.55, 0.9, "beacon_red", 8)

	# Massive cylindrical industrial storage tanks outside East & West bent walls
	var tanks: Array[Dictionary] = [
		{"name": "StorageTankW1", "pos": _north_pos(-64.0, 0.0, 62.0), "r": 7.2, "h": 15.0},
		{"name": "StorageTankW2", "pos": _south_pos(-64.0, 0.0, 62.0), "r": 7.6, "h": 16.5},
		{"name": "StorageTankE1", "pos": _north_pos(64.0, 0.0, 56.0), "r": 7.5, "h": 15.5},
		{"name": "StorageTankE2", "pos": _south_pos(64.0, 0.0, 56.0), "r": 7.0, "h": 14.5},
	]
	for tspec in tanks:
		var tpos: Vector3 = tspec["pos"] as Vector3
		var tr: float = float(tspec["r"])
		var th: float = float(tspec["h"])
		var tank := Node3D.new()
		tank.name = String(tspec["name"])
		tank.position = tpos
		parent.add_child(tank)

		_add_cyl(tank, "TankBody", Vector3(0.0, th * 0.5, 0.0), tr, tr, th, "rust", 14)
		_add_cyl(tank, "TankBand", Vector3(0.0, th * 0.55, 0.0), tr + 0.18, tr + 0.18, 1.4, "hazard", 14)
		_add_cyl(tank, "TankRoof", Vector3(0.0, th + 0.8, 0.0), tr * 0.82, tr + 0.2, 1.6, "steel_dark", 14)
		_add_box(tank, "Catwalk", Vector3(0.0, th + 1.8, 0.0), Vector3(tr * 2.2, 0.35, 1.4), "steel")

	# Overhead pipeline bridges outside the outer East/West bends
	_add_cyl(parent, "SkylinePipeWest", Vector3(-68.0, 12.0, 0.0), 0.75, 0.75, 64.0, "steel", 10, Vector3(90.0, 0.0, 0.0))
	_add_cyl(parent, "SkylinePipeEast", Vector3(68.0, 12.5, 0.0), 0.75, 0.75, 64.0, "steel", 10, Vector3(90.0, 0.0, 0.0))

	# Distant factory warehouse silhouettes beyond North & South bent walls (s > 195)
	_add_box(parent, "FactoryHallNorthW", _north_pos(-26.0, 11.0, 202.0), Vector3(34.0, 22.0, 22.0), "concrete_dark", Vector3(0.0, BEND_HALF_ANGLE_DEG, 0.0))
	_add_box(parent, "FactoryHallNorthE", _north_pos(26.0, 13.0, 204.0), Vector3(36.0, 26.0, 24.0), "concrete_dark", Vector3(0.0, BEND_HALF_ANGLE_DEG, 0.0))
	_add_box(parent, "FactoryHallSouthW", _south_pos(-26.0, 10.5, 202.0), Vector3(34.0, 21.0, 22.0), "concrete_dark", Vector3(0.0, -BEND_HALF_ANGLE_DEG, 0.0))
	_add_box(parent, "FactoryHallSouthE", _south_pos(26.0, 12.0, 204.0), Vector3(36.0, 24.0, 24.0), "concrete_dark", Vector3(0.0, -BEND_HALF_ANGLE_DEG, 0.0))


func _build_battlefield_props(parent: Node3D) -> void:
	# Oil drum clusters tucked tightly against existing cover/fortress flanks (zero nav interference)
	var drum_clusters: Array[Vector3] = [
		_south_pos(-12.8, 0.0, 154.5),
		_south_pos(12.8, 0.0, 154.5),
		_north_pos(-12.8, 0.0, 154.5),
		_north_pos(12.8, 0.0, 154.5),
		Vector3(-14.0, 0.0, -15.5),
		Vector3(14.0, 0.0, 15.5),
		_north_pos(-37.2, 0.0, 26.8),
		_south_pos(-24.8, 0.0, 26.8),
		_north_pos(39.2, 0.0, 88.0),
		_south_pos(30.8, 0.0, 88.0),
	]
	var drum_mats: Array[String] = ["rust", "olive", "steel_dark"]
	for c_i in range(drum_clusters.size()):
		var base_pos: Vector3 = drum_clusters[c_i]
		var cluster := Node3D.new()
		cluster.name = "OilDrumCluster_%d" % c_i
		cluster.position = base_pos
		parent.add_child(cluster)
		_add_cyl(cluster, "DrumA", Vector3(0.0, 0.55, 0.0), 0.34, 0.34, 1.1, drum_mats[c_i % 3], 10)
		_add_cyl(cluster, "DrumB", Vector3(0.74, 0.55, 0.22), 0.34, 0.34, 1.1, drum_mats[(c_i + 1) % 3], 10)
		_add_cyl(cluster, "DrumC", Vector3(0.28, 0.55, -0.72), 0.34, 0.34, 1.1, drum_mats[(c_i + 2) % 3], 10)

	# Concrete Jersey barriers tucked along road shoulders & perimeter walls
	var barrier_specs: Array[Dictionary] = [
		{"pos": _south_pos(-7.6, 0.0, 126.0), "rot": -BEND_HALF_ANGLE_DEG},
		{"pos": _south_pos(7.6, 0.0, 126.0), "rot": -BEND_HALF_ANGLE_DEG},
		{"pos": _north_pos(-7.6, 0.0, 126.0), "rot": BEND_HALF_ANGLE_DEG},
		{"pos": _north_pos(7.6, 0.0, 126.0), "rot": BEND_HALF_ANGLE_DEG},
		{"pos": _south_pos(-24.2, 0.0, 56.0), "rot": -BEND_HALF_ANGLE_DEG + 90.0},
		{"pos": _north_pos(-24.2, 0.0, 56.0), "rot": BEND_HALF_ANGLE_DEG + 90.0},
	]
	for b_i in range(barrier_specs.size()):
		var bpos: Vector3 = barrier_specs[b_i]["pos"] as Vector3
		var brot: float = float(barrier_specs[b_i]["rot"])
		var barrier := Node3D.new()
		barrier.name = "ConcreteBarrier_%d" % b_i
		barrier.position = bpos
		barrier.rotation_degrees = Vector3(0.0, brot, 0.0)
		parent.add_child(barrier)
		_add_box(barrier, "Base", Vector3(0.0, 0.28, 0.0), Vector3(3.2, 0.56, 0.82), "concrete")
		_add_box(barrier, "Top", Vector3(0.0, 0.78, 0.0), Vector3(3.15, 0.48, 0.42), "concrete_dark")
		_add_box(barrier, "Stripe", Vector3(0.0, 0.88, 0.0), Vector3(2.9, 0.16, 0.46), "hazard")

	# Industrial sector signs & warning poles near base entrances & road forks
	var sign_specs: Array[Dictionary] = [
		{"pos": _south_pos(-18.5, 0.0, 134.0), "rot": -BEND_HALF_ANGLE_DEG},
		{"pos": _south_pos(18.5, 0.0, 134.0), "rot": -BEND_HALF_ANGLE_DEG},
		{"pos": _north_pos(-18.5, 0.0, 134.0), "rot": BEND_HALF_ANGLE_DEG},
		{"pos": _north_pos(18.5, 0.0, 134.0), "rot": BEND_HALF_ANGLE_DEG},
		{"pos": Vector3(-17.5, 0.0, 12.0), "rot": 0.0},
		{"pos": Vector3(-17.5, 0.0, -12.0), "rot": 0.0},
	]
	for s_i in range(sign_specs.size()):
		var sspec: Dictionary = sign_specs[s_i]
		var sign_node := Node3D.new()
		sign_node.name = "WarningSign_%d" % s_i
		sign_node.position = sspec["pos"] as Vector3
		sign_node.rotation_degrees = Vector3(0.0, float(sspec["rot"]), 0.0)
		parent.add_child(sign_node)
		_add_cyl(sign_node, "Pole", Vector3(0.0, 1.6, 0.0), 0.08, 0.10, 3.2, "steel", 6)
		_add_box(sign_node, "SignBoard", Vector3(0.0, 2.75, 0.0), Vector3(1.5, 0.85, 0.12), "hazard")

	# Perimeter industrial streetlamps along bent East & West outer walls
	for ls in [38.0, 88.0, 146.0]:
		for lx in [-43.5, 43.5]:
			var inward: float = -signf(lx)
			for is_south in [true, false]:
				var lamp := Node3D.new()
				var half_tag: String = "S" if is_south else "N"
				lamp.name = "StreetLamp_%s_%d_%d" % [half_tag, int(signf(lx)), int(ls)]
				lamp.position = _south_pos(lx, 0.0, ls) if is_south else _north_pos(lx, 0.0, ls)
				lamp.rotation_degrees = Vector3(0.0, -BEND_HALF_ANGLE_DEG if is_south else BEND_HALF_ANGLE_DEG, 0.0)
				parent.add_child(lamp)
				_add_cyl(lamp, "Pole", Vector3(0.0, 4.5, 0.0), 0.12, 0.18, 9.0, "steel", 6)
				_add_box(lamp, "Arm", Vector3(inward * 1.1, 8.85, 0.0), Vector3(2.2, 0.18, 0.18), "steel_dark")
				_add_box(lamp, "Head", Vector3(inward * 2.0, 8.65, 0.0), Vector3(0.85, 0.18, 0.45), "lamp_warm")


func _get_static_body_box_size(body: StaticBody3D) -> Vector3:
	for child in body.get_children():
		if child is CollisionShape3D:
			var col := child as CollisionShape3D
			if col.shape is BoxShape3D:
				return (col.shape as BoxShape3D).size
	return Vector3.ZERO


func _get_anchor(path: String) -> Marker3D:
	var node: Node = get_node_or_null(path)
	if node is Marker3D:
		return node as Marker3D
	var leaf_name: String = path.get_file()
	var fallback: Node = find_child(leaf_name, true, false)
	if fallback is Marker3D:
		return fallback as Marker3D
	return null


func _node_map_transform(node: Node3D) -> Transform3D:
	if node.is_inside_tree():
		return node.global_transform
	var xform: Transform3D = node.transform
	var cur: Node = node.get_parent()
	while cur != null and cur != self:
		if cur is Node3D:
			xform = (cur as Node3D).transform * xform
		cur = cur.get_parent()
	return xform


func _collect_supply_zones(root: Node, out_zones: Array[Node]) -> void:
	for child in root.get_children():
		if child is SupplyRepairZone or child.is_in_group("supply_repair_zones"):
			out_zones.append(child)
		else:
			_collect_supply_zones(child, out_zones)


func _collect_relay_plants(root: Node, out_plants: Array[RelayPlant]) -> void:
	for child in root.get_children():
		if child is RelayPlant:
			out_plants.append(child as RelayPlant)
		else:
			_collect_relay_plants(child, out_plants)


func _collect_plant_supply_stations(root: Node, out_stations: Array[PlantSupplyStation]) -> void:
	for child in root.get_children():
		if child is PlantSupplyStation:
			out_stations.append(child as PlantSupplyStation)
		else:
			_collect_plant_supply_stations(child, out_stations)


func _collect_base_cores(root: Node, out_cores: Array[BaseCore]) -> void:
	for child in root.get_children():
		if child is BaseCore:
			out_cores.append(child as BaseCore)
		else:
			_collect_base_cores(child, out_cores)


func _collect_defense_turrets(root: Node, out_turrets: Array[DefenseTurret], team_id_filter: int) -> void:
	for child in root.get_children():
		if child is DefenseTurret:
			var turret := child as DefenseTurret
			if team_id_filter < 0 or turret.team_id == team_id_filter:
				out_turrets.append(turret)
		else:
			_collect_defense_turrets(child, out_turrets, team_id_filter)


func _collect_destructible_barricades(root: Node, out_barricades: Array[DestructibleBarricade]) -> void:
	for child in root.get_children():
		if child is DestructibleBarricade:
			out_barricades.append(child as DestructibleBarricade)
		else:
			_collect_destructible_barricades(child, out_barricades)


func _collect_minimap_obstacles(root: Node, out_rects: Array[Rect2]) -> void:
	for child in root.get_children():
		if child is StaticBody3D and child.is_in_group("minimap_obstacles"):
			var rect: Rect2 = _compute_body_xz_rect(child as StaticBody3D)
			if rect.size.x > 0.0 and rect.size.y > 0.0:
				out_rects.append(rect)
		_collect_minimap_obstacles(child, out_rects)


func _compute_body_xz_rect(body: StaticBody3D) -> Rect2:
	var body_xform: Transform3D = _node_map_transform(body)
	var has_bounds := false
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF

	for child in body.get_children():
		if child is CollisionShape3D:
			var col := child as CollisionShape3D
			if col.shape is BoxShape3D:
				var box := col.shape as BoxShape3D
				var half: Vector3 = box.size * 0.5
				var shape_xform: Transform3D = body_xform * col.transform
				var corners: Array[Vector3] = [
					Vector3(-half.x, 0.0, -half.z),
					Vector3(half.x, 0.0, -half.z),
					Vector3(half.x, 0.0, half.z),
					Vector3(-half.x, 0.0, half.z),
				]
				for corner in corners:
					var world_pt: Vector3 = shape_xform * corner
					min_x = minf(min_x, world_pt.x)
					max_x = maxf(max_x, world_pt.x)
					min_z = minf(min_z, world_pt.z)
					max_z = maxf(max_z, world_pt.z)
					has_bounds = true

	if not has_bounds:
		return Rect2()
	return Rect2(Vector2(min_x, min_z), Vector2(max_x - min_x, max_z - min_z))
