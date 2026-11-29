class_name DustTrailVFX
extends Node3D

@onready var _dust_particles: CPUParticles3D = get_node_or_null("DustParticles") as CPUParticles3D
@onready var _spark_particles: CPUParticles3D = get_node_or_null("SparkParticles") as CPUParticles3D

var _is_emitting: bool = false


func set_emitting(active: bool, intensity: float = 1.0) -> void:
	_is_emitting = active
	if _dust_particles != null:
		_dust_particles.emitting = active
		var clamped := clampf(intensity, 0.3, 2.0)
		_dust_particles.scale_amount_min = 0.55 * clamped
		_dust_particles.scale_amount_max = 1.45 * clamped


func set_drift_sparks(active: bool) -> void:
	if _spark_particles != null:
		_spark_particles.emitting = active


func is_emitting() -> bool:
	return _is_emitting
