class_name SquadRosterManager
extends Node

signal ai_mech_spawned(mech: Node, team_id: int, role_id: String, callsign: String)
signal ai_mech_destroyed(team_id: int, role_id: String, callsign: String)

const FRIENDLY_ROLES: Array[String] = ["assault", "striker", "heavy", "support"]
const ENEMY_ROLES: Array[String] = ["assault", "vanguard", "striker", "heavy", "support"]

const PILE_BUNKER_WEAPON_PATH: String = "res://data/weapons/pile_bunker.tres"
const FRIENDLY_WEAPON_OVERRIDES: Array[String] = [PILE_BUNKER_WEAPON_PATH, "", "", ""]
const ENEMY_WEAPON_OVERRIDES: Array[String] = [PILE_BUNKER_WEAPON_PATH, "", "", "", ""]

# Max 1 missile carrier per team (Heavy slot), remaining AI dispersed across other Q-gadgets
const FRIENDLY_Q_GADGETS: Array[String] = ["roller_boost", "roller_boost", "javelin", "repair_torch"]
const ENEMY_Q_GADGETS: Array[String] = ["roller_boost", "self_repair", "roller_boost", "javelin", "repair_torch"]

# Max 1 smoke carrier per team across 5v5 AI
const FRIENDLY_X_GADGETS: Array[String] = ["flare", "recon_sensor", "ammo_pack", "smoke"]
const ENEMY_X_GADGETS: Array[String] = ["flare", "recon_sensor", "flare", "ammo_pack", "smoke"]

const DEFAULT_PRESET_PATHS: Dictionary = {
	"assault": "res://data/mechs/assault_preset.tres",
	"heavy": "res://data/mechs/heavy_preset.tres",
	"support": "res://data/mechs/support_preset.tres",
	"striker": "res://data/mechs/striker_preset.tres",
	"vanguard": "res://data/mechs/vanguard_preset.tres",
}

const FALLBACK_SCENE_PATHS: Dictionary = {
	"assault": "res://scenes/mechs/BipedRollerMech.tscn",
	"heavy": "res://scenes/mechs/QuadTankMech.tscn",
	"support": "res://scenes/mechs/BipedRollerMech.tscn",
	"striker": "res://scenes/mechs/MuscleBipedMech.tscn",
	"vanguard": "res://scenes/mechs/HeavyBipedMech.tscn",
}

const AI_CONTROLLER_SCRIPT_PATH: String = "res://scripts/ai/MechAIController.gd"

@export var ai_respawn_delay: float = 7.0
@export var player_respawn_delay: float = 6.0
@export var ai_aim_inaccuracy_deg: float = 4.0
@export var ai_damage_scale: float = 0.85
@export var spawn_scatter_radius: float = 2.8
## 計測用: true のとき、プレイヤー枠（味方5機目）も AI(vanguard) で埋める。既定 false（本番はプレイヤーが5人目）。
@export var player_slot_as_ai: bool = false
## 計測用: true のとき、味方(team 0)も敵側と完全に同一の役割・ガジェット・武器構成にする（マップ非対称性の検出用）。既定 false。
@export var mirror_enemy_roster: bool = false

var ai_controller_factory: Callable = Callable()

var _mech_parent: Node3D = null
var _match_manager: Node = null
var _presets: Dictionary = {}
var _scene_cache: Dictionary = {}
var _weapon_cache: Dictionary = {}
var _slots: Array[Dictionary] = []
var _is_setup: bool = false
var _respawn_counter: int = 0
var _ai_locked: bool = false


func _ready() -> void:
	add_to_group("squad_roster_managers")


func _physics_process(delta: float) -> void:
	if _is_setup:
		step_respawns(delta)


func set_ai_controller_factory(factory: Callable) -> void:
	ai_controller_factory = factory


func set_ai_locked(locked: bool) -> void:
	_ai_locked = locked
	for slot in _slots:
		var ctrl: Node = slot.get("ai_controller", null) as Node
		if ctrl != null and is_instance_valid(ctrl) and ctrl.has_method("set_combat_locked"):
			ctrl.call("set_combat_locked", _ai_locked)


func is_ai_locked() -> bool:
	return _ai_locked


func setup_squads(mech_parent: Node3D, match_manager: Node, presets: Dictionary = {}) -> void:
	_mech_parent = mech_parent
	_match_manager = match_manager
	_load_presets(presets)
	_is_setup = true
	reset_squads()


func reset_squads() -> void:
	_despawn_all_mechs()
	_slots.clear()
	_respawn_counter = 0

	if not _is_setup or _mech_parent == null or not is_instance_valid(_mech_parent):
		return

	var slot_idx: int = 0
	for team_id in [0, 1]:
		var cfg: Dictionary = _get_team_config(team_id)
		var roles: Array = cfg["roles"]
		var q_list: Array = cfg["q"]
		var x_list: Array = cfg["x"]
		var w_list: Array = cfg["w"]
		for i in range(roles.size()):
			var role_id: String = str(roles[i])
			var q_gid: String = str(q_list[i]) if i < q_list.size() else GadgetLoadoutComponent.get_default_q_gadget_for_role(role_id)
			var x_gid: String = str(x_list[i]) if i < x_list.size() else _get_default_x_gadget_for_role(role_id)
			var w_path: String = str(w_list[i]) if i < w_list.size() else ""
			var callsign: String = ("ALLY-%d" % (i + 2)) if team_id == 0 else ("ENEMY-%d" % (i + 1))
			_slots.append(_make_slot(slot_idx, team_id, i, role_id, callsign, q_gid, x_gid, w_path))
			slot_idx += 1

	for i in range(_slots.size()):
		_spawn_slot_mech(i, false)


## 指定チームの編成（役割・Q/Xガジェット・武器上書き）を返す。既定の本番編成は定数どおり。
func _get_team_config(team_id: int) -> Dictionary:
	if team_id == 1 or mirror_enemy_roster:
		return {
			"roles": ENEMY_ROLES.duplicate(),
			"q": ENEMY_Q_GADGETS.duplicate(),
			"x": ENEMY_X_GADGETS.duplicate(),
			"w": ENEMY_WEAPON_OVERRIDES.duplicate(),
		}
	var roles: Array = FRIENDLY_ROLES.duplicate()
	var q_list: Array = FRIENDLY_Q_GADGETS.duplicate()
	var x_list: Array = FRIENDLY_X_GADGETS.duplicate()
	var w_list: Array = FRIENDLY_WEAPON_OVERRIDES.duplicate()
	if player_slot_as_ai:
		# 5機目は敵側5機目と同じ vanguard 構成（Q=self_repair, X=flare, 武器は既定）
		roles.append("vanguard")
		q_list.append("self_repair")
		x_list.append("flare")
		w_list.append("")
	return {"roles": roles, "q": q_list, "x": x_list, "w": w_list}

func clear_squads() -> void:
	_despawn_all_mechs()
	_slots.clear()
	_respawn_counter = 0


func step_respawns(delta: float) -> void:
	if not _is_setup or _ai_locked:
		return
	if _is_match_ended():
		return

	var dt: float = maxf(0.0, delta)
	if dt <= 0.0:
		return

	for i in range(_slots.size()):
		var slot: Dictionary = _slots[i]
		if not bool(slot["pending_respawn"]):
			continue
		var remaining: float = float(slot["respawn_timer"]) - dt
		slot["respawn_timer"] = remaining
		if remaining <= 0.0:
			_despawn_slot_mech(slot)
			_spawn_slot_mech(i, true)


func get_team_mechs(team_id: int, alive_only: bool = true) -> Array[Node]:
	var result: Array[Node] = []
	for slot in _slots:
		if int(slot["team_id"]) != team_id:
			continue
		var mech: Node = slot["mech"] as Node
		if mech == null or not is_instance_valid(mech):
			continue
		if alive_only and not (bool(slot["alive"]) and _is_mech_alive(mech)):
			continue
		result.append(mech)
	return result


func get_all_ai_controllers(team_id: int = -1) -> Array[Node]:
	var result: Array[Node] = []
	for slot in _slots:
		if team_id >= 0 and int(slot["team_id"]) != team_id:
			continue
		var ctrl: Node = slot["ai_controller"] as Node
		if ctrl == null or not is_instance_valid(ctrl):
			continue
		result.append(ctrl)
	return result


func get_minimap_units(player_mech: Node = null) -> Array[Dictionary]:
	var units: Array[Dictionary] = []
	var observer_team: int = 0

	if player_mech != null and is_instance_valid(player_mech):
		var p_pos: Vector3 = _extract_node_position(player_mech)
		var p_team: int = int(player_mech.get("team_id")) if "team_id" in player_mech else 0
		observer_team = p_team
		var p_role: String = str(player_mech.get("role_id")) if "role_id" in player_mech else "assault"
		var p_alive: bool = _is_mech_alive(player_mech)
		if p_alive:
			units.append({
				"position": p_pos,
				"team_id": p_team,
				"role_id": p_role,
				"is_player": true,
				"alive": true,
				"callsign": "ALLY-1",
			})

	var active_smoke_clouds: Array[Node] = []
	var active_recon_sensors: Array[Node] = []
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			for cloud: Node in tree.get_nodes_in_group("smoke_clouds"):
				if not is_instance_valid(cloud):
					continue
				if "is_expired" in cloud and bool(cloud.get("is_expired")):
					continue
				active_smoke_clouds.append(cloud)
			for sensor: Node in tree.get_nodes_in_group("recon_sensors"):
				if not is_instance_valid(sensor):
					continue
				if "is_expired" in sensor and bool(sensor.get("is_expired")):
					continue
				if sensor.has_method("is_alive") and not bool(sensor.call("is_alive")):
					continue
				if "team_id" in sensor and int(sensor.get("team_id")) != observer_team:
					continue
				active_recon_sensors.append(sensor)

	for slot in _slots:
		var mech: Node = slot["mech"] as Node
		if mech == null or not is_instance_valid(mech):
			continue
		if not (bool(slot["alive"]) and _is_mech_alive(mech)):
			continue
		var m_pos: Vector3 = _extract_node_position(mech)
		var unit_team: int = int(slot["team_id"])
		units.append({
			"position": m_pos,
			"team_id": unit_team,
			"role_id": str(slot["role_id"]),
			"is_player": false,
			"alive": true,
			"concealed": _is_unit_concealed_on_minimap_cached(mech, m_pos, unit_team, observer_team, active_smoke_clouds, active_recon_sensors),
			"callsign": str(slot["callsign"]),
		})

	return units


func _is_unit_concealed_on_minimap_cached(
	mech: Node,
	world_pos: Vector3,
	unit_team: int,
	observer_team: int,
	smoke_clouds: Array[Node],
	recon_sensors: Array[Node]
) -> bool:
	if smoke_clouds.is_empty():
		return false
	var check_pos: Vector3 = world_pos + Vector3(0.0, 1.5, 0.0)
	var in_smoke: bool = false
	for cloud: Node in smoke_clouds:
		if cloud.has_method("is_point_obscured") and bool(cloud.call("is_point_obscured", check_pos)):
			in_smoke = true
			break
	if not in_smoke:
		return false
	if mech != null and is_instance_valid(mech) and mech.has_method("is_muzzle_flash_revealed") and bool(mech.call("is_muzzle_flash_revealed")):
		return false
	if unit_team != observer_team:
		for sensor: Node in recon_sensors:
			if sensor.has_method("is_point_detected") and bool(sensor.call("is_point_detected", world_pos)):
				return false
	return true


func _is_unit_concealed_on_minimap(mech: Node, world_pos: Vector3, unit_team: int, observer_team: int) -> bool:
	if not _is_position_in_disruptor_smoke(world_pos):
		return false
	if mech != null and is_instance_valid(mech) and mech.has_method("is_muzzle_flash_revealed") and bool(mech.call("is_muzzle_flash_revealed")):
		return false
	if unit_team != observer_team and _is_point_detected_by_recon_sensor(world_pos, observer_team):
		return false
	return true


func _is_point_detected_by_recon_sensor(world_pos: Vector3, observer_team: int) -> bool:
	if not is_inside_tree():
		return false
	var tree: SceneTree = get_tree()
	if tree == null:
		return false
	for sensor in tree.get_nodes_in_group("recon_sensors"):
		if not is_instance_valid(sensor):
			continue
		if "is_expired" in sensor and bool(sensor.get("is_expired")):
			continue
		if sensor.has_method("is_alive") and not bool(sensor.call("is_alive")):
			continue
		if "team_id" in sensor and int(sensor.get("team_id")) != observer_team:
			continue
		if sensor.has_method("is_point_detected") and bool(sensor.call("is_point_detected", world_pos)):
			return true
	return false


func _is_position_in_disruptor_smoke(world_pos: Vector3) -> bool:
	if not is_inside_tree():
		return false
	var tree: SceneTree = get_tree()
	if tree == null:
		return false
	var check_pos: Vector3 = world_pos + Vector3(0.0, 1.5, 0.0)
	for cloud in tree.get_nodes_in_group("smoke_clouds"):
		if not is_instance_valid(cloud):
			continue
		if "is_expired" in cloud and bool(cloud.get("is_expired")):
			continue
		if cloud.has_method("is_point_obscured") and bool(cloud.call("is_point_obscured", check_pos)):
			return true
	return false


func get_roster_counts() -> Dictionary:
	var friendly_ai: int = 0
	var enemy_ai: int = 0
	var friendly_alive: int = 0
	var enemy_alive: int = 0

	for slot in _slots:
		var t_id: int = int(slot["team_id"])
		var mech: Node = slot["mech"] as Node
		var is_alive: bool = (
			bool(slot["alive"])
			and mech != null
			and is_instance_valid(mech)
			and _is_mech_alive(mech)
		)
		if t_id == 0:
			friendly_ai += 1
			if is_alive:
				friendly_alive += 1
		elif t_id == 1:
			enemy_ai += 1
			if is_alive:
				enemy_alive += 1

	return {
		"friendly_ai": friendly_ai,
		"enemy_ai": enemy_ai,
		"friendly_alive": friendly_alive,
		"enemy_alive": enemy_alive,
	}


func get_slot_info(callsign: String) -> Dictionary:
	for slot in _slots:
		if str(slot["callsign"]) == callsign:
			return slot.duplicate(false)
	return {}


func _make_slot(slot_index: int, team_id: int, team_slot: int, role_id: String, callsign: String, q_gadget_id: String = "", x_gadget_id: String = "", weapon_path: String = "") -> Dictionary:
	return {
		"slot_index": slot_index,
		"team_id": team_id,
		"team_slot": team_slot,
		"role_id": role_id,
		"q_gadget_id": q_gadget_id,
		"x_gadget_id": x_gadget_id,
		"weapon_path": weapon_path,
		"callsign": callsign,
		"mech": null,
		"ai_controller": null,
		"alive": false,
		"pending_respawn": false,
		"respawn_timer": 0.0,
	}


static func _get_default_x_gadget_for_role(role_id: String) -> String:
	match role_id.to_lower().strip_edges():
		"heavy":
			return "ammo_pack"
		"support":
			return "smoke"
		_:
			return "flare"


func _load_presets(custom_presets: Dictionary) -> void:
	_presets.clear()
	for role_key in DEFAULT_PRESET_PATHS.keys():
		var role_id: String = str(role_key)
		var resolved: MechPresetData = null
		if custom_presets.has(role_id) and custom_presets[role_id] is MechPresetData:
			resolved = custom_presets[role_id] as MechPresetData
		else:
			var path: String = str(DEFAULT_PRESET_PATHS[role_id])
			if ResourceLoader.exists(path):
				resolved = ResourceLoader.load(path) as MechPresetData
		if resolved != null:
			_presets[role_id] = resolved


func _spawn_slot_mech(slot_index: int, prefer_forward_plant: bool) -> Node:
	if slot_index < 0 or slot_index >= _slots.size():
		return null
	if _mech_parent == null or not is_instance_valid(_mech_parent):
		return null

	var slot: Dictionary = _slots[slot_index]
	var team_id: int = int(slot["team_id"])
	var team_slot: int = int(slot["team_slot"])
	var role_id: String = str(slot["role_id"])
	var callsign: String = str(slot["callsign"])

	var preset: MechPresetData = _presets.get(role_id, null) as MechPresetData
	var scene_path: String = ""
	if preset != null and not preset.mech_scene_path.is_empty():
		scene_path = preset.mech_scene_path
	else:
		scene_path = str(FALLBACK_SCENE_PATHS.get(role_id, "res://scenes/mechs/BipedRollerMech.tscn"))

	var packed: PackedScene = _load_cached_scene(scene_path)
	if packed == null:
		return null

	var mech: Node = packed.instantiate()
	if mech == null:
		return null

	mech.name = callsign
	if "team_id" in mech:
		mech.set("team_id", team_id)
	if "role_id" in mech:
		mech.set("role_id", role_id)

	_mech_parent.add_child(mech)

	var spawn_tf: Transform3D = _select_spawn_transform(team_id, team_slot, prefer_forward_plant)
	if mech is Node3D:
		var mech_3d: Node3D = mech as Node3D
		if mech_3d.is_inside_tree():
			mech_3d.global_transform = spawn_tf
		else:
			mech_3d.transform = spawn_tf

	var q_gadget_id: String = str(slot.get("q_gadget_id", ""))
	var x_gadget_id: String = str(slot.get("x_gadget_id", ""))
	var weapon_override_path: String = str(slot.get("weapon_path", ""))
	if preset != null and mech.has_method("apply_preset"):
		var weapon: WeaponData = _load_weapon_by_path(weapon_override_path) if not weapon_override_path.is_empty() else null
		if weapon == null:
			weapon = _load_default_weapon(preset)
		mech.call("apply_preset", preset, weapon, q_gadget_id)
	elif not q_gadget_id.is_empty() and mech.has_method("set_q_gadget"):
		mech.call("set_q_gadget", q_gadget_id)
	if not x_gadget_id.is_empty() and mech.has_method("set_x_gadget"):
		mech.call("set_x_gadget", x_gadget_id)

	_apply_ai_damage_scale(mech)
	if prefer_forward_plant and mech.has_method("set_spawn_protection"):
		mech.call("set_spawn_protection", 2.5)

	var ai_ctrl: Node = _attach_ai_controller(mech, team_id, role_id, callsign)

	if mech.has_signal("mech_destroyed"):
		var cb := Callable(self, "_on_ai_mech_destroyed").bind(slot_index)
		if not mech.is_connected("mech_destroyed", cb):
			mech.connect("mech_destroyed", cb)

	slot["mech"] = mech
	slot["ai_controller"] = ai_ctrl
	slot["alive"] = true
	slot["pending_respawn"] = false
	slot["respawn_timer"] = 0.0

	ai_mech_spawned.emit(mech, team_id, role_id, callsign)
	return mech


func _apply_ai_damage_scale(mech: Node) -> void:
	if mech == null or not is_instance_valid(mech):
		return
	var scale: float = clampf(ai_damage_scale, 0.05, 5.0)
	if is_equal_approx(scale, 1.0):
		return
	if "weapon_controller" in mech:
		var wc: Variant = mech.get("weapon_controller")
		if is_instance_valid(wc) and wc is Object and "damage" in (wc as Object):
			var base_dmg: float = float((wc as Object).get("damage"))
			(wc as Object).set("damage", base_dmg * scale)


func _attach_ai_controller(mech: Node, team_id: int, role_id: String, callsign: String) -> Node:
	var ctrl: Node = null

	if ai_controller_factory.is_valid():
		var created: Variant = ai_controller_factory.call(mech, team_id, role_id, callsign)
		if created is Node:
			ctrl = created as Node
	elif ResourceLoader.exists(AI_CONTROLLER_SCRIPT_PATH):
		var ai_res: Resource = ResourceLoader.load(AI_CONTROLLER_SCRIPT_PATH)
		if ai_res is Script and (ai_res as Script).can_instantiate():
			var instance: Variant = (ai_res as Script).new()
			if instance is Node:
				ctrl = instance as Node
			elif instance is Object and not (instance is RefCounted):
				(instance as Object).free()

	if ctrl == null:
		return null

	if ctrl.name.is_empty():
		ctrl.name = "MechAIController"

	if ctrl.get_parent() == null:
		mech.add_child(ctrl)

	if "aim_inaccuracy_deg" in ctrl:
		ctrl.set("aim_inaccuracy_deg", ai_aim_inaccuracy_deg)
	if "team_id" in ctrl:
		ctrl.set("team_id", team_id)
	if ctrl.has_method("bind_mech"):
		ctrl.call("bind_mech", mech, role_id, callsign)
	if ctrl.has_method("set_combat_locked"):
		ctrl.call("set_combat_locked", _ai_locked)

	return ctrl


func _on_ai_mech_destroyed(slot_index: int) -> void:
	if slot_index < 0 or slot_index >= _slots.size():
		return

	var slot: Dictionary = _slots[slot_index]
	if not bool(slot["alive"]):
		return

	var team_id: int = int(slot["team_id"])
	var role_id: String = str(slot["role_id"])
	var callsign: String = str(slot["callsign"])

	slot["alive"] = false
	slot["pending_respawn"] = true
	slot["respawn_timer"] = maxf(0.0, ai_respawn_delay)

	if _match_manager != null and is_instance_valid(_match_manager) and _match_manager.has_method("on_mech_destroyed"):
		_match_manager.call("on_mech_destroyed", team_id)

	ai_mech_destroyed.emit(team_id, role_id, callsign)


func _select_spawn_transform(team_id: int, team_slot: int, prefer_forward_plant: bool) -> Transform3D:
	var fallback_yaw: float = deg_to_rad(-15.0) if team_id == 0 else deg_to_rad(195.0)
	var base_tf: Transform3D = Transform3D(
		Basis(Vector3.UP, fallback_yaw),
		Vector3(-38.0464, 0.2, 141.9911 if team_id == 0 else -141.9911)
	)
	var chosen_tf: Transform3D = base_tf

	if _match_manager != null and is_instance_valid(_match_manager) and _match_manager.has_method("get_available_spawn_points"):
		var raw_points: Variant = _match_manager.call("get_available_spawn_points", team_id)
		if raw_points is Array and not (raw_points as Array).is_empty():
			var points: Array = raw_points as Array
			var plant_points: Array[Dictionary] = []
			var found_base: bool = false

			for item in points:
				if not (item is Dictionary):
					continue
				var pt: Dictionary = item as Dictionary
				if bool(pt.get("is_base", false)):
					if pt.get("transform") is Transform3D:
						base_tf = pt["transform"] as Transform3D
					elif pt.get("position") is Vector3:
						base_tf = Transform3D(Basis.IDENTITY, pt["position"] as Vector3)
					found_base = true
				else:
					plant_points.append(pt)

			if prefer_forward_plant and not plant_points.is_empty():
				var picked: Dictionary = _pick_forward_plant(plant_points, team_id, team_slot)
				if not picked.is_empty() and picked.get("transform") is Transform3D:
					chosen_tf = picked["transform"] as Transform3D
				elif not picked.is_empty() and picked.get("position") is Vector3:
					chosen_tf = Transform3D(Basis.IDENTITY, picked["position"] as Vector3)
				else:
					chosen_tf = base_tf
			elif found_base:
				chosen_tf = base_tf
			else:
				var first_pt: Dictionary = points[0] as Dictionary
				if first_pt.get("transform") is Transform3D:
					chosen_tf = first_pt["transform"] as Transform3D
				elif first_pt.get("position") is Vector3:
					chosen_tf = Transform3D(Basis.IDENTITY, first_pt["position"] as Vector3)

	var scatter: Vector3 = _compute_scatter_offset(team_slot, prefer_forward_plant, chosen_tf.basis)
	if prefer_forward_plant:
		_respawn_counter += 1
	chosen_tf.origin = _resolve_clear_scatter_origin(chosen_tf.origin, scatter)
	return chosen_tf


func _pick_forward_plant(plant_points: Array[Dictionary], team_id: int, team_slot: int) -> Dictionary:
	var safe_points: Array[Dictionary] = []
	for pt in plant_points:
		if bool(pt.get("is_safe", true)) and not bool(pt.get("is_contested", false)):
			safe_points.append(pt)
	if safe_points.is_empty():
		return {}
	if safe_points.size() == 1:
		return safe_points[0]

	# Sort by forward-most Z (team 0 advances toward -Z; team 1 advances toward +Z)
	var best_z: float = INF if team_id == 0 else -INF
	var z_values: Array[float] = []
	for pt in safe_points:
		var pos: Vector3 = _extract_point_position(pt)
		z_values.append(pos.z)
		if team_id == 0:
			best_z = minf(best_z, pos.z)
		else:
			best_z = maxf(best_z, pos.z)

	# Collect safe plants within 8m of the forward-most line so squadmates spread across lanes
	var front_candidates: Array[Dictionary] = []
	for i in range(safe_points.size()):
		if absf(z_values[i] - best_z) <= 8.0:
			front_candidates.append(safe_points[i])

	if front_candidates.is_empty():
		return safe_points[0]

	var pick_idx: int = (team_slot + _respawn_counter) % front_candidates.size()
	return front_candidates[pick_idx]


func _compute_scatter_offset(team_slot: int, is_respawn: bool = false, spawn_basis: Basis = Basis.IDENTITY) -> Vector3:
	var radius: float = clampf(spawn_scatter_radius, 0.0, 20.0)
	if radius <= 0.001:
		return Vector3.ZERO
	if is_respawn:
		var lateral_radius: float = minf(radius, 3.0)
		var slot_sign: float = -1.0 if ((team_slot + _respawn_counter) % 2 == 0) else 1.0
		var lateral_mag: float = lateral_radius * (0.45 + 0.15 * float(team_slot % 4))
		var back_mag: float = minf(radius * 0.5, 1.5) * float((team_slot + _respawn_counter) % 3) * 0.5
		var right_dir := Vector3(spawn_basis.x.x, 0.0, spawn_basis.x.z)
		right_dir = right_dir.normalized() if right_dir.length_squared() > 0.0001 else Vector3.RIGHT
		var back_dir := Vector3(spawn_basis.z.x, 0.0, spawn_basis.z.z)
		back_dir = back_dir.normalized() if back_dir.length_squared() > 0.0001 else Vector3.BACK
		return right_dir * (slot_sign * lateral_mag) + back_dir * back_mag
	var base_angle: float = (TAU / 5.0) * float(team_slot)
	return Vector3(cos(base_angle) * radius, 0.0, sin(base_angle) * radius)


func _resolve_clear_scatter_origin(base_origin: Vector3, scatter: Vector3) -> Vector3:
	if scatter.length_squared() <= 0.0001:
		return base_origin
	if _mech_parent == null or not is_instance_valid(_mech_parent) or not _mech_parent.is_inside_tree():
		return base_origin + scatter
	var world: World3D = _mech_parent.get_world_3d()
	if world == null or world.direct_space_state == null:
		return base_origin + scatter
	var space_state: PhysicsDirectSpaceState3D = world.direct_space_state
	var ray_query := PhysicsRayQueryParameters3D.new()
	ray_query.collide_with_bodies = true
	ray_query.collide_with_areas = false
	for candidate_offset in [scatter, -scatter, scatter * 0.5, Vector3.ZERO]:
		var cand: Vector3 = base_origin + candidate_offset
		if candidate_offset.length_squared() <= 0.0001:
			return cand
		ray_query.from = base_origin + Vector3(0.0, 1.5, 0.0)
		ray_query.to = cand + Vector3(0.0, 1.5, 0.0)
		var hit: Dictionary = space_state.intersect_ray(ray_query)
		if hit.is_empty():
			return cand
	return base_origin


func _despawn_all_mechs() -> void:
	for slot in _slots:
		_despawn_slot_mech(slot)


func _despawn_slot_mech(slot: Dictionary) -> void:
	var slot_index: int = int(slot.get("slot_index", -1))
	var mech: Node = slot.get("mech", null) as Node
	var ctrl: Node = slot.get("ai_controller", null) as Node

	if mech != null and is_instance_valid(mech):
		if mech.has_signal("mech_destroyed") and slot_index >= 0:
			var cb := Callable(self, "_on_ai_mech_destroyed").bind(slot_index)
			if mech.is_connected("mech_destroyed", cb):
				mech.disconnect("mech_destroyed", cb)
		if mech.is_in_group("mechs"):
			mech.remove_from_group("mechs")
		mech.queue_free()

	if ctrl != null and is_instance_valid(ctrl):
		if mech == null or not is_instance_valid(mech) or not mech.is_ancestor_of(ctrl):
			ctrl.queue_free()

	slot["mech"] = null
	slot["ai_controller"] = null
	slot["alive"] = false
	slot["pending_respawn"] = false
	slot["respawn_timer"] = 0.0


func _load_cached_scene(scene_path: String) -> PackedScene:
	if scene_path.is_empty():
		return null
	if _scene_cache.has(scene_path):
		return _scene_cache[scene_path] as PackedScene
	if not ResourceLoader.exists(scene_path):
		return null
	var packed: PackedScene = ResourceLoader.load(scene_path) as PackedScene
	if packed != null:
		_scene_cache[scene_path] = packed
	return packed


func _load_weapon_by_path(path: String) -> WeaponData:
	if path.is_empty():
		return null
	if _weapon_cache.has(path):
		return _weapon_cache[path] as WeaponData
	if not ResourceLoader.exists(path):
		return null
	var weapon: WeaponData = ResourceLoader.load(path) as WeaponData
	if weapon != null:
		_weapon_cache[path] = weapon
	return weapon


func _load_default_weapon(preset: MechPresetData) -> WeaponData:
	if preset == null or preset.default_weapon_path.is_empty():
		return null
	return _load_weapon_by_path(preset.default_weapon_path)


func _is_match_ended() -> bool:
	if _match_manager == null or not is_instance_valid(_match_manager):
		return false
	if "is_match_ended" in _match_manager:
		return bool(_match_manager.get("is_match_ended"))
	return false


func _is_mech_alive(mech: Node) -> bool:
	if mech == null or not is_instance_valid(mech):
		return false
	if mech.has_method("is_destroyed"):
		return not bool(mech.call("is_destroyed"))
	if mech.has_method("get_part_damage_component"):
		var pdc: Variant = mech.call("get_part_damage_component")
		if is_instance_valid(pdc) and pdc is Object and (pdc as Object).has_method("is_destroyed"):
			return not bool((pdc as Object).call("is_destroyed"))
	return true


func _extract_node_position(node: Node) -> Vector3:
	if is_instance_valid(node) and node is Node3D:
		var n3d: Node3D = node as Node3D
		return n3d.global_position if n3d.is_inside_tree() else n3d.position
	return Vector3.ZERO


func _extract_point_position(pt: Dictionary) -> Vector3:
	if pt.get("position") is Vector3:
		return pt["position"] as Vector3
	if pt.get("transform") is Transform3D:
		return (pt["transform"] as Transform3D).origin
	return Vector3.ZERO
