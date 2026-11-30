class_name SmokeCloud
extends Area3D

signal cloud_expired(cloud: SmokeCloud)

@export var duration: float = 6.5
@export var cloud_radius: float = 5.5
@export var fade_out_time: float = 1.5
@export var team_id: int = -1
@export var is_disruptor: bool = false
@export var decoy_radius: float = 0.0

var elapsed: float = 0.0
var is_expired: bool = false

@onready var _collision_shape: CollisionShape3D = get_node_or_null("CollisionShape3D") as CollisionShape3D
@onready var _visual_root: Node3D = get_node_or_null("VisualRoot") as Node3D
@onready var _smoke_particles: CPUParticles3D = get_node_or_null("SmokeParticles") as CPUParticles3D


func _ready() -> void:
	add_to_group("smoke_clouds")
	if is_disruptor and not is_in_group("disruptor_smoke"):
		add_to_group("disruptor_smoke")
	_sync_radius()


func _process(delta: float) -> void:
	step_lifetime(delta)


func step_lifetime(delta: float) -> void:
	if is_expired:
		return
	var dt: float = maxf(0.0, delta)
	elapsed += dt

	var remaining: float = maxf(0.0, duration - elapsed)
	if fade_out_time > 0.0 and remaining < fade_out_time:
		var ratio: float = clampf(remaining / fade_out_time, 0.0, 1.0)
		if _smoke_particles != null:
			_smoke_particles.emitting = false
		if _visual_root != null:
			var base_scale: float = cloud_radius / 6.5 if cloud_radius > 0.0 else 1.0
			var s: float = lerpf(0.25, 1.0, ratio) * base_scale
			_visual_root.scale = Vector3.ONE * s

	if elapsed >= duration:
		is_expired = true
		if is_in_group("smoke_clouds"):
			remove_from_group("smoke_clouds")
		if is_in_group("disruptor_smoke"):
			remove_from_group("disruptor_smoke")
		cloud_expired.emit(self)
		queue_free()


func is_active_decoy() -> bool:
	return is_disruptor and not is_expired


func set_disruptor_mode(enabled: bool, owner_team: int = -1, distract_radius: float = 18.0) -> void:
	is_disruptor = enabled
	team_id = owner_team
	decoy_radius = maxf(cloud_radius, distract_radius)
	if is_disruptor and not is_expired and not is_in_group("disruptor_smoke"):
		add_to_group("disruptor_smoke")
	elif not is_disruptor and is_in_group("disruptor_smoke"):
		remove_from_group("disruptor_smoke")


func get_remaining_time() -> float:
	if is_expired:
		return 0.0
	return maxf(0.0, duration - elapsed)


func is_point_obscured(point: Vector3) -> bool:
	if is_expired:
		return false
	var center: Vector3 = global_position if is_inside_tree() else position
	return center.distance_squared_to(point) <= cloud_radius * cloud_radius


func is_segment_obscured(from_pos: Vector3, to_pos: Vector3) -> bool:
	if is_expired:
		return false
	var center: Vector3 = global_position if is_inside_tree() else position
	var ab: Vector3 = to_pos - from_pos
	var len_sq: float = ab.length_squared()
	if len_sq <= 0.0001:
		return is_point_obscured(from_pos)
	var t: float = clampf((center - from_pos).dot(ab) / len_sq, 0.0, 1.0)
	var closest: Vector3 = from_pos + ab * t
	return center.distance_squared_to(closest) <= cloud_radius * cloud_radius


func _sync_radius() -> void:
	if _collision_shape != null and _collision_shape.shape is SphereShape3D:
		var sphere: SphereShape3D = _collision_shape.shape as SphereShape3D
		sphere.radius = cloud_radius
	if _visual_root != null and cloud_radius > 0.0:
		var base_scale: float = cloud_radius / 6.5
		_visual_root.scale = Vector3.ONE * base_scale
