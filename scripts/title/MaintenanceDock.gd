class_name MaintenanceDock
extends Node3D

@export var beacon_pulse_speed: float = 2.2
@export var beacon_min_energy: float = 0.35
@export var beacon_max_energy: float = 2.4

var _elapsed: float = 0.0
var _beacon_lights: Array[OmniLight3D] = []


func _ready() -> void:
	_collect_beacons()


func _collect_beacons() -> void:
	_beacon_lights.clear()
	var beacons_root: Node = get_node_or_null("Lighting/Beacons")
	if beacons_root == null:
		return
	for child in beacons_root.get_children():
		var light: OmniLight3D = child.get_node_or_null("BeaconLight") as OmniLight3D
		if light != null:
			_beacon_lights.append(light)


func _process(delta: float) -> void:
	if _beacon_lights.is_empty():
		return
	_elapsed += delta
	for i in range(_beacon_lights.size()):
		var light: OmniLight3D = _beacon_lights[i]
		if not is_instance_valid(light):
			continue
		var phase: float = _elapsed * beacon_pulse_speed + float(i) * 2.1
		var pulse: float = 0.5 + 0.5 * sin(phase)
		# Sharpen the pulse slightly so it reads like a rotating industrial warning beacon.
		var shaped: float = pulse * pulse
		light.light_energy = lerpf(beacon_min_energy, beacon_max_energy, shaped)


func get_anchor(anchor_name: String) -> Marker3D:
	return get_node_or_null("Anchors/" + anchor_name) as Marker3D


func get_primary_bay_anchor() -> Marker3D:
	return get_anchor("PrimaryBayAnchor")


func get_sub_bay_anchor() -> Marker3D:
	return get_anchor("SubBayAnchor")


func get_left_arm_mount() -> Marker3D:
	return get_anchor("LeftArmMount")


func get_right_arm_mount() -> Marker3D:
	return get_anchor("RightArmMount")


func get_gantry_arm_mount() -> Marker3D:
	return get_anchor("GantryArmMount")
