class_name DamageStatusVFX
extends Node3D

const SPARKS_SCENE: PackedScene = preload("res://scenes/vfx/DamageSparksVFX.tscn")
const SMOKE_SCENE: PackedScene = preload("res://scenes/vfx/DamageSmokeVFX.tscn")

@export var torso_offset: Vector3 = Vector3(0.0, 1.8, 0.0)
@export var legs_offset: Vector3 = Vector3(0.0, 0.45, 0.0)
@export var arms_offset: Vector3 = Vector3(0.0, 2.0, 0.45)
@export_range(0.0, 1.0, 0.05) var torso_critical_smoke_ratio: float = 0.35

var _damage_component: PartDamageComponent = null
var _sparks_by_part: Dictionary = {}
var _smoke_by_part: Dictionary = {}
var _part_broken: Dictionary = {
	PartDamageComponent.PART_TORSO: false,
	PartDamageComponent.PART_LEGS: false,
	PartDamageComponent.PART_ARMS: false,
}
var _torso_critical: bool = false
var _destroyed: bool = false
var _nodes_built: bool = false


func _ready() -> void:
	_ensure_vfx_nodes()
	_refresh_emitters()


func bind_damage_component(component: PartDamageComponent) -> void:
	if _damage_component != null and is_instance_valid(_damage_component):
		if _damage_component.part_damaged.is_connected(_on_part_damaged):
			_damage_component.part_damaged.disconnect(_on_part_damaged)
		if _damage_component.part_broken.is_connected(_on_part_broken):
			_damage_component.part_broken.disconnect(_on_part_broken)
		if _damage_component.part_repaired.is_connected(_on_part_repaired):
			_damage_component.part_repaired.disconnect(_on_part_repaired)
		if _damage_component.mech_destroyed.is_connected(_on_mech_destroyed):
			_damage_component.mech_destroyed.disconnect(_on_mech_destroyed)

	_damage_component = component
	_ensure_vfx_nodes()
	if _damage_component == null:
		return

	if not _damage_component.part_damaged.is_connected(_on_part_damaged):
		_damage_component.part_damaged.connect(_on_part_damaged)
	if not _damage_component.part_broken.is_connected(_on_part_broken):
		_damage_component.part_broken.connect(_on_part_broken)
	if not _damage_component.part_repaired.is_connected(_on_part_repaired):
		_damage_component.part_repaired.connect(_on_part_repaired)
	if not _damage_component.mech_destroyed.is_connected(_on_mech_destroyed):
		_damage_component.mech_destroyed.connect(_on_mech_destroyed)

	sync_from_component(_damage_component)


func sync_from_component(component: PartDamageComponent) -> void:
	_ensure_vfx_nodes()
	if component == null:
		return
	for part_name: String in PartDamageComponent.ALL_PARTS:
		_part_broken[part_name] = component.is_part_broken(part_name)
	_torso_critical = component.get_part_hp_ratio(PartDamageComponent.PART_TORSO) <= torso_critical_smoke_ratio
	_destroyed = component.is_destroyed()
	_refresh_emitters()


func set_part_broken(part_name: String, broken: bool) -> void:
	var key: String = part_name.to_lower()
	if not PartDamageComponent.is_valid_part(key):
		return
	_ensure_vfx_nodes()
	_part_broken[key] = broken
	_refresh_emitters()


func set_torso_critical(critical: bool) -> void:
	_ensure_vfx_nodes()
	_torso_critical = critical
	_refresh_emitters()


func set_destroyed(destroyed: bool) -> void:
	_ensure_vfx_nodes()
	_destroyed = destroyed
	_refresh_emitters()


func is_sparks_emitting(part_name: String = "") -> bool:
	_ensure_vfx_nodes()
	if part_name != "":
		var particles: CPUParticles3D = _get_spark_particles(part_name.to_lower())
		return particles != null and particles.emitting
	for key: String in PartDamageComponent.ALL_PARTS:
		var particles: CPUParticles3D = _get_spark_particles(key)
		if particles != null and particles.emitting:
			return true
	return false


func is_smoke_emitting(part_name: String = "") -> bool:
	_ensure_vfx_nodes()
	if part_name != "":
		return _is_part_smoke_emitting(part_name.to_lower())
	for key: String in PartDamageComponent.ALL_PARTS:
		if _is_part_smoke_emitting(key):
			return true
	return false


func is_any_vfx_active() -> bool:
	return is_sparks_emitting() or is_smoke_emitting()


func _ensure_vfx_nodes() -> void:
	if _nodes_built:
		return
	_nodes_built = true

	var offsets: Dictionary = {
		PartDamageComponent.PART_TORSO: torso_offset,
		PartDamageComponent.PART_LEGS: legs_offset,
		PartDamageComponent.PART_ARMS: arms_offset,
	}

	for part_name: String in PartDamageComponent.ALL_PARTS:
		var mount_name: String = part_name.capitalize() + "VFXMount"
		var mount: Node3D = get_node_or_null(mount_name) as Node3D
		if mount == null:
			mount = Node3D.new()
			mount.name = mount_name
			mount.position = offsets[part_name]
			add_child(mount)

		var sparks_node: Node3D = mount.get_node_or_null("DamageSparksVFX") as Node3D
		if sparks_node == null and SPARKS_SCENE != null:
			sparks_node = SPARKS_SCENE.instantiate() as Node3D
			if sparks_node != null:
				sparks_node.name = "DamageSparksVFX"
				mount.add_child(sparks_node)
		_sparks_by_part[part_name] = sparks_node

		var smoke_node: Node3D = mount.get_node_or_null("DamageSmokeVFX") as Node3D
		if smoke_node == null and SMOKE_SCENE != null:
			smoke_node = SMOKE_SCENE.instantiate() as Node3D
			if smoke_node != null:
				smoke_node.name = "DamageSmokeVFX"
				mount.add_child(smoke_node)
		_smoke_by_part[part_name] = smoke_node


func _refresh_emitters() -> void:
	var torso_broken: bool = bool(_part_broken.get(PartDamageComponent.PART_TORSO, false)) or _destroyed
	var legs_broken: bool = bool(_part_broken.get(PartDamageComponent.PART_LEGS, false))
	var arms_broken: bool = bool(_part_broken.get(PartDamageComponent.PART_ARMS, false))

	# Torso: black smoke when critical/broken/destroyed, sparks when broken/destroyed
	_set_part_vfx(PartDamageComponent.PART_TORSO, torso_broken, torso_broken or _torso_critical, false)
	# Legs: sparks + white smoke when broken
	_set_part_vfx(PartDamageComponent.PART_LEGS, legs_broken, false, legs_broken)
	# Arms: sparks + white smoke when broken
	_set_part_vfx(PartDamageComponent.PART_ARMS, arms_broken, false, arms_broken)


func _set_part_vfx(part_name: String, sparks_on: bool, black_smoke_on: bool, white_smoke_on: bool) -> void:
	var spark_particles: CPUParticles3D = _get_spark_particles(part_name)
	if spark_particles != null:
		spark_particles.emitting = sparks_on

	var smoke_root: Node3D = _smoke_by_part.get(part_name, null) as Node3D
	if smoke_root != null:
		var black_smoke: CPUParticles3D = smoke_root.get_node_or_null("BlackSmokeParticles") as CPUParticles3D
		if black_smoke != null:
			black_smoke.emitting = black_smoke_on
		var white_smoke: CPUParticles3D = smoke_root.get_node_or_null("WhiteSmokeParticles") as CPUParticles3D
		if white_smoke != null:
			white_smoke.emitting = white_smoke_on


func _get_spark_particles(part_name: String) -> CPUParticles3D:
	var sparks_root: Node3D = _sparks_by_part.get(part_name, null) as Node3D
	if sparks_root == null:
		return null
	return sparks_root.get_node_or_null("SparkParticles") as CPUParticles3D


func _is_part_smoke_emitting(part_name: String) -> bool:
	var smoke_root: Node3D = _smoke_by_part.get(part_name, null) as Node3D
	if smoke_root == null:
		return false
	var black_smoke: CPUParticles3D = smoke_root.get_node_or_null("BlackSmokeParticles") as CPUParticles3D
	var white_smoke: CPUParticles3D = smoke_root.get_node_or_null("WhiteSmokeParticles") as CPUParticles3D
	return (black_smoke != null and black_smoke.emitting) or (white_smoke != null and white_smoke.emitting)


func _on_part_damaged(part_name: String, _amount: float, current_hp: float, max_hp: float) -> void:
	if part_name == PartDamageComponent.PART_TORSO and max_hp > 0.0:
		_torso_critical = (current_hp / max_hp) <= torso_critical_smoke_ratio
		_refresh_emitters()


func _on_part_broken(part_name: String) -> void:
	set_part_broken(part_name, true)


func _on_part_repaired(part_name: String, current_hp: float, max_hp: float) -> void:
	if _damage_component != null and is_instance_valid(_damage_component):
		_part_broken[part_name] = _damage_component.is_part_broken(part_name)
	else:
		_part_broken[part_name] = false
	if part_name == PartDamageComponent.PART_TORSO and max_hp > 0.0:
		_torso_critical = (current_hp / max_hp) <= torso_critical_smoke_ratio
	_refresh_emitters()


func _on_mech_destroyed() -> void:
	set_destroyed(true)
