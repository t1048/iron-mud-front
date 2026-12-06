class_name VfxPoolManager
extends Node

const VFX_MUZZLE_FLASH: StringName = &"muzzle_flash"
const VFX_IMPACT: StringName = &"impact"
const VFX_GUNSMOKE: StringName = &"gunsmoke"
const VFX_SHELL_CASING: StringName = &"shell_casing"

const PROJECTILE_SCENE_PATH: String = "res://scenes/weapons/BallisticProjectile.tscn"
const MUZZLE_FLASH_SCENE_PATH: String = "res://scenes/vfx/MuzzleFlashVFX.tscn"
const IMPACT_VFX_SCENE_PATH: String = "res://scenes/vfx/ImpactVFX.tscn"
const GUNSMOKE_SCENE_PATH: String = "res://scenes/vfx/GunsmokeVFX.tscn"
const SHELL_CASING_SCENE_PATH: String = "res://scenes/vfx/ShellCasingVFX.tscn"

static var instance: VfxPoolManager = null

var _projectile_scene: PackedScene = null

@export var projectile_initial_pool: int = 48
@export var projectile_max_pool: int = 160
@export var vfx_initial_pool: int = 16
@export var vfx_max_pool: int = 64
@export var max_active_dynamic_lights: int = 4
@export var dynamic_light_max_distance: float = 45.0

var _projectile_free: Array[Node] = []
var _projectile_active: Array[Node] = []

# Dictionary[StringName, Array[Node]]
var _vfx_free: Dictionary = {}
var _vfx_active: Dictionary = {}
var _vfx_scenes: Dictionary = {}

var _active_dynamic_lights: int = 0
var _warmed_up: bool = false
var _warmup_nodes: Array[Node] = []
var _warmup_frames_remaining: int = 0


func _init() -> void:
	for key: StringName in [VFX_MUZZLE_FLASH, VFX_IMPACT, VFX_GUNSMOKE, VFX_SHELL_CASING]:
		_vfx_free[key] = []
		_vfx_active[key] = []


func _ensure_scenes_loaded() -> void:
	if _projectile_scene == null:
		_projectile_scene = ResourceLoader.load(PROJECTILE_SCENE_PATH) as PackedScene
	if _vfx_scenes.is_empty():
		_vfx_scenes = {
			VFX_MUZZLE_FLASH: ResourceLoader.load(MUZZLE_FLASH_SCENE_PATH) as PackedScene,
			VFX_IMPACT: ResourceLoader.load(IMPACT_VFX_SCENE_PATH) as PackedScene,
			VFX_GUNSMOKE: ResourceLoader.load(GUNSMOKE_SCENE_PATH) as PackedScene,
			VFX_SHELL_CASING: ResourceLoader.load(SHELL_CASING_SCENE_PATH) as PackedScene,
		}


func _enter_tree() -> void:
	instance = self


func _exit_tree() -> void:
	if instance == self:
		instance = null
	_active_dynamic_lights = 0
	_warmup_nodes.clear()
	_warmup_frames_remaining = 0


func _ready() -> void:
	set_process(false)


func _process(_delta: float) -> void:
	if _warmup_frames_remaining <= 0:
		set_process(false)
		return
	_warmup_frames_remaining -= 1
	if _warmup_frames_remaining <= 0:
		for node: Node in _warmup_nodes:
			if node == null or not is_instance_valid(node):
				continue
			_stop_warmup_node(node)
		_warmup_nodes.clear()
		set_process(false)


func warmup() -> void:
	if _warmed_up:
		return
	_warmed_up = true
	_ensure_scenes_loaded()

	var target_proj_count: int = maxi(0, mini(projectile_initial_pool, projectile_max_pool))
	while _get_total_projectile_count() < target_proj_count:
		var proj: Node = _create_projectile_instance()
		if proj == null:
			break
		_projectile_free.append(proj)

	var target_vfx_count: int = maxi(0, mini(vfx_initial_pool, vfx_max_pool))
	var is_headless: bool = DisplayServer.get_name() == "headless"
	for key_var: Variant in _vfx_scenes.keys():
		var vfx_key: StringName = key_var as StringName
		var free_list: Array = _vfx_free[vfx_key] as Array
		while _get_total_vfx_count(vfx_key) < target_vfx_count:
			var vfx: Node = _create_vfx_instance(vfx_key)
			if vfx == null:
				break
			free_list.append(vfx)
		if not is_headless and not free_list.is_empty():
			var sample_vfx: Node = free_list[0] as Node
			if sample_vfx != null and is_instance_valid(sample_vfx):
				_trigger_shader_warmup(sample_vfx)

	if not _warmup_nodes.is_empty():
		_warmup_frames_remaining = 2
		set_process(true)


func acquire_projectile() -> Node:
	_ensure_scenes_loaded()
	_prune_invalid_nodes(_projectile_free)
	_prune_invalid_nodes(_projectile_active)

	var proj: Node = null
	if not _projectile_free.is_empty():
		proj = _projectile_free.pop_back() as Node
	elif _get_total_projectile_count() < projectile_max_pool:
		proj = _create_projectile_instance()
	elif not _projectile_active.is_empty():
		proj = _projectile_active.pop_front() as Node
	else:
		proj = _create_projectile_instance()

	if proj == null:
		return null

	if proj is Node3D:
		(proj as Node3D).visible = true
	proj.set_physics_process(true)
	proj.set_process(true)
	_projectile_active.append(proj)
	return proj


func release_projectile(proj: Node) -> void:
	if proj == null or not is_instance_valid(proj):
		return

	var active_idx: int = _projectile_active.find(proj)
	if active_idx >= 0:
		_projectile_active.remove_at(active_idx)

	if proj is Node3D:
		(proj as Node3D).visible = false
	proj.set_physics_process(false)
	proj.set_process(false)

	if not _projectile_free.has(proj):
		_projectile_free.append(proj)


func spawn_vfx(
	vfx_key: StringName,
	world_pos: Vector3,
	world_basis: Basis = Basis.IDENTITY,
	params: Dictionary = {}
) -> Node:
	_ensure_scenes_loaded()
	if not _vfx_scenes.has(vfx_key):
		return null

	var free_list: Array = _vfx_free[vfx_key] as Array
	var active_list: Array = _vfx_active[vfx_key] as Array
	_prune_invalid_untyped(free_list)
	_prune_invalid_untyped(active_list)

	var vfx: Node = null
	if not free_list.is_empty():
		vfx = free_list.pop_back() as Node
	elif _get_total_vfx_count(vfx_key) < vfx_max_pool:
		vfx = _create_vfx_instance(vfx_key)
	elif not active_list.is_empty():
		vfx = active_list.pop_front() as Node
		if vfx != null and is_instance_valid(vfx) and vfx.has_method("stop_for_pool"):
			vfx.call("stop_for_pool")
	else:
		vfx = _create_vfx_instance(vfx_key)

	if vfx == null:
		return null

	if vfx is Node3D:
		var vfx_3d: Node3D = vfx as Node3D
		if vfx_3d.is_inside_tree():
			vfx_3d.global_position = world_pos
			vfx_3d.global_basis = world_basis
		else:
			vfx_3d.position = world_pos
			vfx_3d.basis = world_basis
		vfx_3d.visible = true

	active_list.append(vfx)
	if vfx.has_method("reset_and_play"):
		vfx.call("reset_and_play", params)
	elif vfx.has_method("trigger"):
		vfx.call("trigger")
	return vfx


func release_vfx(vfx_key: StringName, vfx: Node) -> void:
	if vfx == null or not is_instance_valid(vfx):
		return
	if not _vfx_free.has(vfx_key):
		return

	var active_list: Array = _vfx_active[vfx_key] as Array
	var active_idx: int = active_list.find(vfx)
	if active_idx >= 0:
		active_list.remove_at(active_idx)

	if vfx.has_method("stop_for_pool"):
		vfx.call("stop_for_pool")
	else:
		if vfx is Node3D:
			(vfx as Node3D).visible = false
		vfx.set_process(false)

	var free_list: Array = _vfx_free[vfx_key] as Array
	if not free_list.has(vfx):
		free_list.append(vfx)


func can_use_dynamic_light(world_pos: Vector3) -> bool:
	if _active_dynamic_lights >= max_active_dynamic_lights:
		return false
	if is_inside_tree():
		var vp: Viewport = get_viewport()
		if vp != null:
			var cam: Camera3D = vp.get_camera_3d()
			if cam != null and is_instance_valid(cam):
				var max_dist_sq: float = dynamic_light_max_distance * dynamic_light_max_distance
				if cam.global_position.distance_squared_to(world_pos) > max_dist_sq:
					return false
	return true


func register_active_light() -> void:
	_active_dynamic_lights += 1


func unregister_active_light() -> void:
	_active_dynamic_lights = maxi(0, _active_dynamic_lights - 1)


func get_active_light_count() -> int:
	return _active_dynamic_lights


func _create_projectile_instance() -> Node:
	_ensure_scenes_loaded()
	if _projectile_scene == null:
		return null
	var proj: Node = _projectile_scene.instantiate()
	if proj == null:
		return null
	if proj is Node3D:
		(proj as Node3D).visible = false
	proj.set_physics_process(false)
	proj.set_process(false)
	add_child(proj)
	return proj


func _create_vfx_instance(vfx_key: StringName) -> Node:
	var scene: PackedScene = _vfx_scenes.get(vfx_key, null) as PackedScene
	if scene == null:
		return null
	var vfx: Node = scene.instantiate()
	if vfx == null:
		return null
	var return_cb: Callable = Callable(self, "_on_vfx_finished").bind(vfx_key, vfx)
	if vfx.has_method("prepare_for_pool"):
		vfx.call("prepare_for_pool", return_cb)
	else:
		vfx.set("pool_return_callback", return_cb)
		if vfx is Node3D:
			(vfx as Node3D).visible = false
		vfx.set_process(false)
	add_child(vfx)
	return vfx


func _on_vfx_finished(vfx_key: StringName, vfx: Node) -> void:
	release_vfx(vfx_key, vfx)


func _trigger_shader_warmup(vfx: Node) -> void:
	if vfx is Node3D:
		var vfx_3d: Node3D = vfx as Node3D
		if vfx_3d.is_inside_tree():
			vfx_3d.global_position = Vector3(0.0, -500.0, 0.0)
		else:
			vfx_3d.position = Vector3(0.0, -500.0, 0.0)
		vfx_3d.visible = true
	for child: Node in vfx.get_children():
		if child is GPUParticles3D:
			var gp: GPUParticles3D = child as GPUParticles3D
			gp.emitting = true
		elif child is OmniLight3D:
			(child as OmniLight3D).visible = false
		elif child is MeshInstance3D:
			(child as MeshInstance3D).visible = false
	_warmup_nodes.append(vfx)


func _stop_warmup_node(vfx: Node) -> void:
	for child: Node in vfx.get_children():
		if child is GPUParticles3D:
			var gp: GPUParticles3D = child as GPUParticles3D
			gp.emitting = false
	if vfx is Node3D:
		(vfx as Node3D).visible = false


func _get_total_projectile_count() -> int:
	return _projectile_free.size() + _projectile_active.size()


func _get_total_vfx_count(vfx_key: StringName) -> int:
	var free_list: Array = _vfx_free.get(vfx_key, []) as Array
	var active_list: Array = _vfx_active.get(vfx_key, []) as Array
	return free_list.size() + active_list.size()


func _prune_invalid_nodes(list: Array[Node]) -> void:
	var idx: int = list.size() - 1
	while idx >= 0:
		var item: Node = list[idx]
		if item == null or not is_instance_valid(item):
			list.remove_at(idx)
		idx -= 1


func _prune_invalid_untyped(list: Array) -> void:
	var idx: int = list.size() - 1
	while idx >= 0:
		var item: Variant = list[idx]
		if item == null or not is_instance_valid(item):
			list.remove_at(idx)
		idx -= 1
