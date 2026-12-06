class_name WeaponController
extends Node3D

signal fired(recoil_strength: float)
signal hit_confirmed(hit_pos: Vector3, target: Object)

const PROJECTILE_SCENE: PackedScene = preload("res://scenes/weapons/BallisticProjectile.tscn")
const MUZZLE_FLASH_SCENE: PackedScene = preload("res://scenes/vfx/MuzzleFlashVFX.tscn")
const SHELL_CASING_SCENE: PackedScene = preload("res://scenes/vfx/ShellCasingVFX.tscn")
const GUNSMOKE_SCENE: PackedScene = preload("res://scenes/vfx/GunsmokeVFX.tscn")
const VFX_POOL_MANAGER_PATH: String = "res://scripts/vfx/VfxPoolManager.gd"

static var _vfx_pool_script_checked: bool = false
static var _vfx_pool_script: Script = null

@export var weapon_id: String = ""
@export var weapon_name: String = "30mm Heavy MG"
@export var fire_rate: float = 7.5
@export var muzzle_velocity: float = 110.0
@export var projectile_gravity: float = 9.8
@export var mag_size: int = 40:
	set(value):
		mag_size = maxi(value, 0)
		if not is_node_ready():
			ammo_in_mag = mag_size
		else:
			ammo_in_mag = mini(ammo_in_mag, mag_size)
@export var reserve_ammo: int = 200
@export var reload_time: float = 2.2
@export var base_spread_deg: float = 2.2
@export var anchored_spread_multiplier: float = 0.25
@export var recoil_kick: float = 0.35
@export var damage: float = 18.0
@export var projectile_color: Color = Color(1.0, 0.72, 0.25, 1.0)
@export var is_explosive: bool = false
@export var blast_radius: float = 0.0
@export var muzzle_path: NodePath

var ammo_in_mag: int = 40
var max_reserve_ammo: int = 200
var is_reloading: bool = false
var reload_progress: float = 0.0

var _fire_cooldown: float = 0.0
var _reload_elapsed: float = 0.0
var _last_anchored: bool = false
var _muzzle_node: Node3D = null
var _owner_body: Node = null
var _part_damage: PartDamageComponent = null
var _audio_manager_cache: Node = null


func _ready() -> void:
	max_reserve_ammo = maxi(max_reserve_ammo, reserve_ammo)
	if _muzzle_node == null and not muzzle_path.is_empty():
		var found: Node = get_node_or_null(muzzle_path)
		if found is Node3D:
			_muzzle_node = found as Node3D


func set_muzzle(node: Node3D) -> void:
	_muzzle_node = node


func get_muzzle_node() -> Node3D:
	return _resolve_muzzle()


func set_owner_body(body: Node) -> void:
	_owner_body = body


func set_part_damage_component(component: PartDamageComponent) -> void:
	_part_damage = component


func apply_weapon_data(data: WeaponData) -> void:
	if data == null:
		return
	weapon_id = data.weapon_id
	weapon_name = data.display_name
	damage = data.damage
	fire_rate = data.fire_rate
	muzzle_velocity = data.muzzle_velocity
	projectile_gravity = data.get_projectile_gravity()
	base_spread_deg = data.spread_deg
	mag_size = data.mag_size
	ammo_in_mag = data.mag_size
	reserve_ammo = data.reserve_ammo
	max_reserve_ammo = data.reserve_ammo
	reload_time = data.reload_time
	recoil_kick = data.recoil_pitch
	projectile_color = data.projectile_color
	is_explosive = data.is_explosive
	blast_radius = data.blast_radius
	is_reloading = false
	_reload_elapsed = 0.0
	reload_progress = 0.0
	_fire_cooldown = 0.0


func resupply_ammo(ratio: float = 1.0) -> bool:
	if weapon_id == "pile_bunker":
		return false
	if ratio <= 0.0:
		return false
	var cap: int = maxi(max_reserve_ammo, mag_size * 4)
	if cap <= 0:
		return false
	var prev_reserve: int = reserve_ammo
	var prev_mag: int = ammo_in_mag
	if reserve_ammo < cap:
		var add_rounds: int = maxi(1, int(ceil(float(cap) * clampf(ratio, 0.0, 1.0))))
		reserve_ammo = mini(cap, reserve_ammo + add_rounds)
	elif ratio >= 1.0 and ammo_in_mag < mag_size:
		ammo_in_mag = mag_size
	return reserve_ammo > prev_reserve or ammo_in_mag > prev_mag


func resupply(ratio: float = 1.0) -> bool:
	return resupply_ammo(ratio)


func get_current_spread_deg(is_anchored: bool = false) -> float:
	var mult: float = anchored_spread_multiplier if is_anchored else 1.0
	if _part_damage != null and is_instance_valid(_part_damage):
		mult *= _part_damage.get_spread_multiplier()
	return maxf(0.0, base_spread_deg * mult)


func get_effective_reload_time() -> float:
	var mult: float = 1.0
	if _part_damage != null and is_instance_valid(_part_damage):
		mult = _part_damage.get_reload_time_multiplier()
	return maxf(0.0, reload_time * mult)


func start_reload() -> bool:
	if weapon_id == "pile_bunker":
		return false
	if is_reloading:
		return false
	if ammo_in_mag >= mag_size:
		return false
	if reserve_ammo <= 0:
		return false

	is_reloading = true
	_reload_elapsed = 0.0
	reload_progress = 0.0
	if get_effective_reload_time() <= 0.0:
		_finish_reload()
	return true


func update_weapon(
	delta: float,
	fire_pressed: bool,
	reload_pressed: bool,
	aim_target: Vector3,
	has_aim_target: bool,
	is_anchored: bool
) -> void:
	_last_anchored = is_anchored
	_fire_cooldown = maxf(0.0, _fire_cooldown - delta)

	if weapon_id == "pile_bunker":
		if fire_pressed:
			var pb: Node = _get_owner_pile_bunker()
			if pb != null and pb.has_method("try_trigger"):
				var use_yaw: bool = false
				var aim_yaw: float = 0.0
				if has_aim_target and _owner_body is Node3D:
					var owner_3d: Node3D = _owner_body as Node3D
					var owner_pos: Vector3 = owner_3d.global_position if owner_3d.is_inside_tree() else owner_3d.position
					var to_aim: Vector3 = aim_target - owner_pos
					if Vector2(to_aim.x, to_aim.z).length_squared() > 0.25:
						aim_yaw = atan2(-to_aim.x, -to_aim.z)
						use_yaw = true
				pb.call("try_trigger", aim_yaw, use_yaw)
		return

	if is_reloading:
		var effective_reload: float = get_effective_reload_time()
		_reload_elapsed += delta
		if effective_reload <= 0.0 or _reload_elapsed >= effective_reload:
			_finish_reload()
		else:
			reload_progress = clampf(_reload_elapsed / effective_reload, 0.0, 1.0)
		return

	if reload_pressed:
		if start_reload():
			return

	if fire_pressed:
		if ammo_in_mag <= 0:
			if reserve_ammo > 0:
				start_reload()
			return
		if _fire_cooldown <= 0.0:
			_fire_shot(aim_target, has_aim_target, is_anchored)


func get_status() -> Dictionary:
	var is_melee: bool = (weapon_id == "pile_bunker")
	var cd_rem: float = 0.0
	var cd_max: float = 0.0
	var pile_state: String = ""
	var is_integrity_locked: bool = false
	var is_ready: bool = true
	if is_melee:
		var pb: Node = _get_owner_pile_bunker()
		if pb != null and is_instance_valid(pb):
			if pb.has_method("get_cooldown_remaining"):
				cd_rem = float(pb.call("get_cooldown_remaining"))
			if pb.has_method("get_cooldown_max"):
				cd_max = float(pb.call("get_cooldown_max"))
			if pb.has_method("get_state"):
				pile_state = str(pb.call("get_state"))
			if pb.has_method("is_integrity_locked"):
				is_integrity_locked = bool(pb.call("is_integrity_locked"))
			if pb.has_method("is_ready"):
				is_ready = bool(pb.call("is_ready"))
			else:
				is_ready = (pile_state == "idle" or pile_state.is_empty()) and cd_rem <= 0.0 and not is_integrity_locked
		else:
			is_ready = false
			var pdc: Node = _part_damage
			if (pdc == null or not is_instance_valid(pdc)) and _owner_body != null and is_instance_valid(_owner_body):
				if _owner_body.has_method("get_part_damage_component"):
					pdc = _owner_body.call("get_part_damage_component") as Node
				else:
					pdc = _owner_body.get_node_or_null("PartDamageComponent")
			if pdc != null and is_instance_valid(pdc):
				for part_name: String in ["torso", "legs", "arms"]:
					var ratio: float = 1.0
					if pdc.has_method("get_part_hp_ratio"):
						ratio = float(pdc.call("get_part_hp_ratio", part_name))
					if ratio + 0.00001 < 0.30:
						is_integrity_locked = true
						break
	return {
		"weapon_id": weapon_id,
		"weapon_name": weapon_name,
		"ammo_in_mag": ammo_in_mag,
		"mag_size": mag_size,
		"reserve_ammo": reserve_ammo,
		"max_reserve_ammo": max_reserve_ammo,
		"is_reloading": is_reloading,
		"reload_progress": reload_progress,
		"effective_reload_time": get_effective_reload_time(),
		"out_of_ammo": false if is_melee else (ammo_in_mag <= 0 and reserve_ammo <= 0),
		"spread_deg": get_current_spread_deg(_last_anchored),
		"is_melee": is_melee,
		"cooldown_remaining": cd_rem,
		"cooldown_max": cd_max,
		"pile_state": pile_state,
		"is_integrity_locked": is_integrity_locked,
		"is_ready": is_ready,
	}


func _get_owner_pile_bunker() -> Node:
	if _owner_body == null or not is_instance_valid(_owner_body):
		return null
	if _owner_body.has_method("get_pile_bunker_component"):
		return _owner_body.call("get_pile_bunker_component") as Node
	return _owner_body.get_node_or_null("PileBunkerComponent")


func _finish_reload() -> void:
	var needed: int = maxi(0, mag_size - ammo_in_mag)
	var transfer: int = mini(needed, reserve_ammo)
	ammo_in_mag += transfer
	reserve_ammo -= transfer
	is_reloading = false
	_reload_elapsed = 0.0
	reload_progress = 0.0


func _fire_shot(aim_target: Vector3, has_aim_target: bool, is_anchored: bool) -> void:
	ammo_in_mag = maxi(0, ammo_in_mag - 1)
	var rate: float = maxf(0.01, fire_rate)
	_fire_cooldown = 1.0 / rate

	var muzzle: Node3D = _resolve_muzzle()
	var muzzle_pos: Vector3 = muzzle.global_position if muzzle.is_inside_tree() else muzzle.position
	var muzzle_basis: Basis = muzzle.global_basis if muzzle.is_inside_tree() else muzzle.basis

	var aim_dir: Vector3 = (-muzzle_basis.z).normalized()
	if has_aim_target:
		var to_target: Vector3 = aim_target - muzzle_pos
		if to_target.length_squared() > 0.01:
			aim_dir = to_target.normalized()
	if aim_dir.length_squared() < 0.0001:
		aim_dir = Vector3.FORWARD

	var spread_deg: float = get_current_spread_deg(is_anchored)
	var shot_dir: Vector3 = _apply_spread(aim_dir, spread_deg)

	var spawn_parent: Node = _get_spawn_parent()
	if spawn_parent != null:
		_spawn_projectile(spawn_parent, muzzle_pos, shot_dir)
		_spawn_muzzle_flash(spawn_parent, muzzle_pos, shot_dir)
		_spawn_gunsmoke(spawn_parent, muzzle_pos, shot_dir)
		_spawn_shell_casing(spawn_parent, muzzle_pos, muzzle_basis, shot_dir)

	_notify_audio_fire(muzzle_pos)

	if _owner_body != null and is_instance_valid(_owner_body) and _owner_body.has_method("notify_weapon_fired"):
		_owner_body.call("notify_weapon_fired", 2.0)

	var recoil_strength: float = recoil_kick * (0.4 if is_anchored else 1.0)
	fired.emit(recoil_strength)

	if ammo_in_mag <= 0 and reserve_ammo > 0:
		start_reload()


func _get_vfx_pool() -> Node:
	if not _vfx_pool_script_checked:
		_vfx_pool_script_checked = true
		if ResourceLoader.exists(VFX_POOL_MANAGER_PATH):
			var res: Resource = ResourceLoader.load(VFX_POOL_MANAGER_PATH)
			if res is Script:
				_vfx_pool_script = res as Script
	if _vfx_pool_script != null:
		var inst: Variant = _vfx_pool_script.get("instance")
		if inst is Node and is_instance_valid(inst):
			return inst as Node
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			var found: Node = tree.get_first_node_in_group("vfx_pool_manager")
			if found != null and is_instance_valid(found):
				return found
	return null


func _get_audio_manager() -> Node:
	if AudioManager.instance != null and is_instance_valid(AudioManager.instance):
		_audio_manager_cache = AudioManager.instance
		return _audio_manager_cache
	if _audio_manager_cache != null and is_instance_valid(_audio_manager_cache):
		return _audio_manager_cache
	if not is_inside_tree():
		return null
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	var found: Node = tree.get_first_node_in_group("audio_manager")
	if found != null and is_instance_valid(found):
		_audio_manager_cache = found
		return _audio_manager_cache
	return null


func _spawn_projectile(spawn_parent: Node, muzzle_pos: Vector3, shot_dir: Vector3) -> void:
	var proj_node: Node = null
	var from_pool: bool = false
	var pool: Node = _get_vfx_pool()
	if pool != null and pool.has_method("acquire_projectile"):
		var acquired: Variant = pool.call("acquire_projectile")
		if acquired is Node and is_instance_valid(acquired):
			proj_node = acquired as Node
			from_pool = true

	if proj_node == null:
		if PROJECTILE_SCENE == null:
			return
		proj_node = PROJECTILE_SCENE.instantiate()

	if proj_node is BallisticProjectile:
		var proj: BallisticProjectile = proj_node as BallisticProjectile
		if from_pool:
			if proj.has_method("reset_for_pool"):
				proj.call("reset_for_pool")
			if proj.has_method("set_pooled"):
				proj.call("set_pooled", true)
		proj.velocity = shot_dir * muzzle_velocity
		proj.gravity = projectile_gravity
		proj.damage = damage
		if _owner_body != null and "team_id" in _owner_body:
			proj.team_id = int(_owner_body.get("team_id"))
		else:
			proj.team_id = -1
		proj.owner_body = _owner_body
		if not proj.impacted.is_connected(_on_projectile_impacted):
			proj.impacted.connect(_on_projectile_impacted)
		if proj.get_parent() == null:
			spawn_parent.add_child(proj)
		if proj.is_inside_tree():
			proj.global_position = muzzle_pos
		else:
			proj.position = muzzle_pos
		proj.visible = true
		proj.set_physics_process(true)
		proj.orient_to_velocity()
	else:
		if not from_pool:
			proj_node.free()


func _spawn_muzzle_flash(spawn_parent: Node, muzzle_pos: Vector3, shot_dir: Vector3) -> void:
	var flash_basis: Basis = _basis_from_forward(shot_dir)
	var pool: Node = _get_vfx_pool()
	if pool != null and pool.has_method("spawn_vfx"):
		var pooled: Variant = pool.call("spawn_vfx", &"muzzle_flash", muzzle_pos, flash_basis, {})
		if pooled != null:
			return
	if MUZZLE_FLASH_SCENE == null:
		return
	var flash_node: Node = MUZZLE_FLASH_SCENE.instantiate()
	if flash_node is Node3D:
		var flash_3d: Node3D = flash_node as Node3D
		spawn_parent.add_child(flash_3d)
		if flash_3d.is_inside_tree():
			flash_3d.global_position = muzzle_pos
			flash_3d.global_basis = flash_basis
		else:
			flash_3d.position = muzzle_pos
			flash_3d.basis = flash_basis
	else:
		flash_node.free()


func _spawn_gunsmoke(spawn_parent: Node, muzzle_pos: Vector3, shot_dir: Vector3) -> void:
	var pool: Node = _get_vfx_pool()
	if pool != null and pool.has_method("spawn_vfx"):
		var pooled: Variant = pool.call("spawn_vfx", &"gunsmoke", muzzle_pos, Basis.IDENTITY, {"forward_dir": shot_dir, "direction": shot_dir})
		if pooled != null:
			return
	if GUNSMOKE_SCENE == null:
		return
	var smoke_node: Node = GUNSMOKE_SCENE.instantiate()
	if smoke_node is Node3D:
		var smoke_3d: Node3D = smoke_node as Node3D
		spawn_parent.add_child(smoke_3d)
		if smoke_3d.is_inside_tree():
			smoke_3d.global_position = muzzle_pos
		else:
			smoke_3d.position = muzzle_pos
		if smoke_3d.has_method("trigger"):
			smoke_3d.call("trigger", shot_dir)
	else:
		smoke_node.free()


func _spawn_shell_casing(spawn_parent: Node, muzzle_pos: Vector3, muzzle_basis: Basis, shot_dir: Vector3) -> void:
	var eject_dir: Vector3 = muzzle_basis.x
	if eject_dir.length_squared() < 0.0001:
		eject_dir = _basis_from_forward(shot_dir).x
	eject_dir = eject_dir.normalized()
	var eject_pos: Vector3 = muzzle_pos - shot_dir.normalized() * 0.45 + eject_dir * 0.12

	var pool: Node = _get_vfx_pool()
	if pool != null and pool.has_method("spawn_vfx"):
		var pooled: Variant = pool.call("spawn_vfx", &"shell_casing", eject_pos, Basis.IDENTITY, {"eject_dir": eject_dir, "direction": eject_dir})
		if pooled != null:
			return
	if SHELL_CASING_SCENE == null:
		return
	var casing_node: Node = SHELL_CASING_SCENE.instantiate()
	if casing_node is Node3D:
		var casing_3d: Node3D = casing_node as Node3D
		spawn_parent.add_child(casing_3d)
		if casing_3d.is_inside_tree():
			casing_3d.global_position = eject_pos
		else:
			casing_3d.position = eject_pos
		if casing_3d.has_method("trigger"):
			casing_3d.call("trigger", eject_dir)
	else:
		casing_node.free()


func _notify_audio_fire(muzzle_pos: Vector3) -> void:
	var audio_mgr: Node = _get_audio_manager()
	if audio_mgr == null:
		return
	var sound_weapon_id: String = weapon_id if not weapon_id.is_empty() else _infer_audio_weapon_id()
	if audio_mgr.has_method("play_gunshot"):
		audio_mgr.call("play_gunshot", sound_weapon_id, muzzle_pos)
	if audio_mgr.has_method("play_shell_clink"):
		audio_mgr.call("play_shell_clink", muzzle_pos)


func _infer_audio_weapon_id() -> String:
	var lower: String = weapon_name.to_lower()
	if lower.contains("smoothbore") or lower.contains("105mm"):
		return "smoothbore_cannon"
	if lower.contains("autocannon") or lower.contains("auto_cannon"):
		return "auto_cannon"
	if lower.contains("submachine") or lower.contains("smg"):
		return "smg"
	return "heavy_mg"


func _on_projectile_impacted(hit_pos: Vector3, _hit_normal: Vector3, collider: Object) -> void:
	hit_confirmed.emit(hit_pos, collider)


func _resolve_muzzle() -> Node3D:
	if _muzzle_node != null and is_instance_valid(_muzzle_node):
		return _muzzle_node
	if not muzzle_path.is_empty():
		var found: Node = get_node_or_null(muzzle_path)
		if found is Node3D:
			_muzzle_node = found as Node3D
			return _muzzle_node
	return self


func _get_spawn_parent() -> Node:
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			if tree.current_scene != null:
				return tree.current_scene
			if tree.root != null:
				return tree.root
	return get_parent()


func _apply_spread(direction: Vector3, spread_deg: float) -> Vector3:
	var fwd: Vector3 = direction.normalized()
	if spread_deg <= 0.0001:
		return fwd
	var max_rad: float = deg_to_rad(spread_deg)
	var angle: float = randf() * TAU
	var radius: float = sqrt(randf()) * max_rad
	var ref_up: Vector3 = Vector3.UP if absf(fwd.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	var right: Vector3 = fwd.cross(ref_up).normalized()
	var up: Vector3 = right.cross(fwd).normalized()
	var offset: Vector3 = (right * cos(angle) + up * sin(angle)) * sin(radius)
	return (fwd * cos(radius) + offset).normalized()


func _basis_from_forward(forward: Vector3) -> Basis:
	var fwd: Vector3 = forward.normalized()
	if fwd.length_squared() < 0.0001:
		return Basis.IDENTITY
	var ref_up: Vector3 = Vector3.UP if absf(fwd.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	var x_axis: Vector3 = fwd.cross(ref_up).normalized()
	var y_axis: Vector3 = x_axis.cross(fwd).normalized()
	return Basis(x_axis, y_axis, -fwd)
