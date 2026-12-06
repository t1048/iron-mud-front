class_name TacticalMinimap
extends Control

const COLOR_BG := Color(0.06, 0.08, 0.06, 0.84)
const COLOR_INNER_BG := Color(0.04, 0.05, 0.04, 0.90)
const COLOR_BORDER := Color(0.45, 0.48, 0.36, 0.90)
const COLOR_GRID := Color(0.26, 0.31, 0.24, 0.35)
const COLOR_OBSTACLE_FILL := Color(0.24, 0.26, 0.22, 0.85)
const COLOR_OBSTACLE_EDGE := Color(0.40, 0.43, 0.36, 0.70)
const COLOR_NORMAL := Color(0.88, 0.90, 0.80, 1.0)
const COLOR_MUTED := Color(0.68, 0.72, 0.60, 1.0)
const COLOR_ALLY := Color(0.36, 0.72, 0.66, 0.98)
const COLOR_ALLY_ZONE := Color(0.24, 0.48, 0.44, 0.22)
const COLOR_ENEMY := Color(0.88, 0.30, 0.22, 0.98)
const COLOR_ENEMY_ZONE := Color(0.62, 0.20, 0.14, 0.22)
const COLOR_NEUTRAL := Color(0.56, 0.58, 0.54, 0.95)
const COLOR_AMBER := Color(0.95, 0.68, 0.18, 1.0)
const COLOR_PLAYER := Color(0.96, 0.94, 0.72, 1.0)
const COLOR_OUTLINE := Color(0.05, 0.06, 0.04, 0.95)
const COLOR_CORE_ALERT := Color(1.0, 0.16, 0.12, 1.0)
const COLOR_SENSOR_FILL := Color(0.28, 0.82, 0.76, 0.10)
const COLOR_SENSOR_RING := Color(0.36, 0.92, 0.84, 0.55)
const COLOR_SENSOR_MARKER := Color(0.42, 0.96, 0.88, 0.95)
const COLOR_FRONTLINE_SPINE := Color(0.55, 0.62, 0.46, 0.42)

const HEADER_HEIGHT: float = 20.0
const PADDING: float = 6.0
const REDRAW_INTERVAL: float = 0.075

var _min_xz: Vector2 = Vector2(-92.0, -184.0)
var _max_xz: Vector2 = Vector2(50.0, 184.0)
var _obstacles: Array[Rect2] = []
var _player_pos: Vector3 = Vector3.ZERO
var _player_yaw: float = 0.0
var _plants: Array = []
var _cores: Array = []
var _units: Array = []
var _recon_sensors: Array[Dictionary] = []
var _friendly_core_alert: bool = false
var _enemy_core_alert: bool = false
var _alert_pulse_time: float = 0.0
var _redraw_timer: float = 0.0
var _redraw_dirty: bool = false
var _has_drawn_update: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if size.x < 1.0 or size.y < 1.0:
		size = Vector2(180.0, 220.0)
	queue_redraw()


func _process(delta: float) -> void:
	var dt: float = maxf(delta, 0.0)
	_redraw_timer += dt
	if _friendly_core_alert or _enemy_core_alert:
		_alert_pulse_time += dt
		_redraw_dirty = true
	if _redraw_dirty and _redraw_timer >= REDRAW_INTERVAL:
		_redraw_timer = 0.0
		_redraw_dirty = false
		queue_redraw()


func configure_bounds(min_xz: Vector2, max_xz: Vector2) -> void:
	_min_xz = Vector2(minf(min_xz.x, max_xz.x), minf(min_xz.y, max_xz.y))
	_max_xz = Vector2(
		maxf(maxf(min_xz.x, max_xz.x), _min_xz.x + 1.0),
		maxf(maxf(min_xz.y, max_xz.y), _min_xz.y + 1.0)
	)
	queue_redraw()


func set_obstacles(rects: Array) -> void:
	_obstacles.clear()
	for item in rects:
		if item is Rect2:
			_obstacles.append(item)
	queue_redraw()


func update_minimap(
	player_pos: Vector3,
	player_yaw: float,
	plants: Array,
	cores: Array,
	units: Array = [],
	recon_sensors: Array = []
) -> void:
	_player_pos = player_pos
	_player_yaw = player_yaw
	_plants = plants.duplicate(false)
	_cores = cores.duplicate(false)
	_units = units.duplicate(false)
	_recon_sensors = _normalize_recon_sensors(recon_sensors)

	var f_alert: bool = false
	var e_alert: bool = false
	for core_item in _cores:
		if not (core_item is Dictionary):
			continue
		var core: Dictionary = core_item
		if bool(core.get("destroyed", false)):
			continue
		var t_id: int = int(core.get("team_id", -1))
		if bool(core.get("under_attack", false)):
			if t_id == 0:
				f_alert = true
			elif t_id == 1:
				e_alert = true
	_friendly_core_alert = f_alert
	_enemy_core_alert = e_alert

	if not _has_drawn_update or _redraw_timer >= REDRAW_INTERVAL:
		_redraw_timer = 0.0
		_redraw_dirty = false
		_has_drawn_update = true
		queue_redraw()
	else:
		_redraw_dirty = true


func set_core_alert(team_id: int, active: bool) -> void:
	if team_id == 0:
		_friendly_core_alert = active
	elif team_id == 1:
		_enemy_core_alert = active
	queue_redraw()


func is_core_alert_flashing(team_id: int = 0) -> bool:
	if team_id == 0:
		return _friendly_core_alert
	if team_id == 1:
		return _enemy_core_alert
	return _friendly_core_alert or _enemy_core_alert


func get_radar_rect() -> Rect2:
	var w: float = maxf(size.x, custom_minimum_size.x)
	var h: float = maxf(size.y, custom_minimum_size.y)
	var inner_w: float = maxf(w - PADDING * 2.0, 16.0)
	var inner_h: float = maxf(h - HEADER_HEIGHT - PADDING * 2.0, 16.0)
	return Rect2(Vector2(PADDING, HEADER_HEIGHT + PADDING), Vector2(inner_w, inner_h))


func world_xz_to_minimap(xz: Vector2) -> Vector2:
	var rect: Rect2 = get_radar_rect()
	var span_x: float = maxf(_max_xz.x - _min_xz.x, 1.0)
	var span_z: float = maxf(_max_xz.y - _min_xz.y, 1.0)
	var nx: float = clampf((xz.x - _min_xz.x) / span_x, 0.0, 1.0)
	var ny: float = clampf((xz.y - _min_xz.y) / span_z, 0.0, 1.0)
	return Vector2(rect.position.x + nx * rect.size.x, rect.position.y + ny * rect.size.y)


func world_to_minimap(world_pos: Vector3) -> Vector2:
	return world_xz_to_minimap(Vector2(world_pos.x, world_pos.z))


func get_obstacle_count() -> int:
	return _obstacles.size()


func set_recon_sensors(sensors: Array) -> void:
	_recon_sensors = _normalize_recon_sensors(sensors)
	queue_redraw()


func get_recon_sensor_count() -> int:
	return _recon_sensors.size()


func get_bounds() -> Dictionary:
	return {"min_xz": _min_xz, "max_xz": _max_xz}


func _draw() -> void:
	var w: float = maxf(size.x, custom_minimum_size.x)
	var h: float = maxf(size.y, custom_minimum_size.y)
	var outer_rect := Rect2(Vector2.ZERO, Vector2(w, h))
	var radar_rect: Rect2 = get_radar_rect()
	var font: Font = ThemeDB.fallback_font

	# Outer military frame
	draw_rect(outer_rect, COLOR_BG, true)
	draw_rect(outer_rect, COLOR_BORDER, false, 2.0)

	# Header text
	if font != null:
		draw_string(font, Vector2(PADDING + 2.0, 15.0), "RADAR // 戦術マップ", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, COLOR_MUTED)
		draw_string(font, Vector2(w - PADDING - 10.0, 15.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, COLOR_AMBER)

	# Inner radar canvas
	draw_rect(radar_rect, COLOR_INNER_BG, true)

	# Base zones (North = Enemy, South = Friendly)
	var zone_h: float = radar_rect.size.y * 0.14
	draw_rect(Rect2(radar_rect.position, Vector2(radar_rect.size.x, zone_h)), COLOR_ENEMY_ZONE, true)
	draw_rect(Rect2(Vector2(radar_rect.position.x, radar_rect.end.y - zone_h), Vector2(radar_rect.size.x, zone_h)), COLOR_ALLY_ZONE, true)

	# Tactical grid lines (4 cols x 6 rows)
	for i in range(1, 4):
		var gx: float = radar_rect.position.x + radar_rect.size.x * (float(i) / 4.0)
		draw_line(Vector2(gx, radar_rect.position.y), Vector2(gx, radar_rect.end.y), COLOR_GRID, 1.0)
	for j in range(1, 6):
		var gy: float = radar_rect.position.y + radar_rect.size.y * (float(j) / 6.0)
		draw_line(Vector2(radar_rect.position.x, gy), Vector2(radar_rect.end.x, gy), COLOR_GRID, 1.0)

	# Obstacle footprints
	for obs in _obstacles:
		var p0: Vector2 = world_xz_to_minimap(obs.position)
		var p1: Vector2 = world_xz_to_minimap(obs.end)
		var r := Rect2(
			Vector2(minf(p0.x, p1.x), minf(p0.y, p1.y)),
			Vector2(maxf(absf(p1.x - p0.x), 2.0), maxf(absf(p1.y - p0.y), 2.0))
		)
		draw_rect(r, COLOR_OBSTACLE_FILL, true)
		draw_rect(r, COLOR_OBSTACLE_EDGE, false, 1.0)

	# Frontline corridor spine (Friendly Core -> Plants A/B/C -> Enemy Core) showing bent route
	var spine_pts := _build_frontline_spine_points()
	if spine_pts.size() >= 2:
		draw_polyline(spine_pts, COLOR_FRONTLINE_SPINE, 1.8, true)

	# Friendly Recon Sensor coverage rings & markers
	if not _recon_sensors.is_empty():
		var span_x: float = maxf(_max_xz.x - _min_xz.x, 1.0)
		var span_z: float = maxf(_max_xz.y - _min_xz.y, 1.0)
		var px_per_m: float = 0.5 * (radar_rect.size.x / span_x + radar_rect.size.y / span_z)
		var max_r: float = maxf(radar_rect.size.x, radar_rect.size.y)
		for sensor in _recon_sensors:
			if int(sensor.get("team_id", -1)) != 0:
				continue
			var s_pos2d: Vector2 = _extract_minimap_pos(sensor.get("position", Vector3.ZERO))
			var world_r: float = maxf(float(sensor.get("radius", 35.0)), 1.0)
			var ring_r: float = clampf(world_r * px_per_m, 6.0, max_r)
			draw_circle(s_pos2d, ring_r, COLOR_SENSOR_FILL)
			draw_arc(s_pos2d, ring_r, 0.0, TAU, 32, COLOR_SENSOR_RING, 1.2)
			draw_circle(s_pos2d, 3.0, COLOR_OUTLINE)
			draw_circle(s_pos2d, 2.0, COLOR_SENSOR_MARKER)

	# Cores
	for core_item in _cores:
		if not (core_item is Dictionary):
			continue
		var core: Dictionary = core_item
		var team_id: int = int(core.get("team_id", -1))
		var destroyed: bool = bool(core.get("destroyed", false))
		var pos2d: Vector2 = _extract_minimap_pos(core.get("position", Vector3.ZERO))
		var col: Color = COLOR_ALLY if team_id == 0 else (COLOR_ENEMY if team_id == 1 else COLOR_NEUTRAL)
		if destroyed:
			col = COLOR_NEUTRAL
		var half: float = 5.0
		var core_rect := Rect2(pos2d - Vector2(half, half), Vector2(half * 2.0, half * 2.0))
		draw_rect(core_rect, COLOR_OUTLINE, true)
		draw_rect(core_rect.grow(-1.0), col, true)
		draw_rect(core_rect, COLOR_NORMAL, false, 1.0)

		var under_attack: bool = not destroyed and (
			bool(core.get("under_attack", false))
			or (team_id == 0 and _friendly_core_alert)
			or (team_id == 1 and _enemy_core_alert)
		)
		if under_attack:
			var pulse: float = 0.5 + 0.5 * sin(_alert_pulse_time * 10.0)
			var ring_radius: float = lerpf(8.5, 17.0, pulse)
			var ring_col := Color(COLOR_CORE_ALERT.r, COLOR_CORE_ALERT.g, COLOR_CORE_ALERT.b, lerpf(0.95, 0.30, pulse))
			draw_arc(pos2d, ring_radius, 0.0, TAU, 24, ring_col, 2.5)
			draw_arc(pos2d, 7.5, 0.0, TAU, 20, COLOR_CORE_ALERT, 1.8)

	# Relay Plants (A / B / C)
	for plant_item in _plants:
		if not (plant_item is Dictionary):
			continue
		var plant: Dictionary = plant_item
		var pid: String = str(plant.get("id", "?")).to_upper()
		var owner_team: int = int(plant.get("owner_team", -1))
		var contested: bool = bool(plant.get("contested", false))
		var pos2d: Vector2 = _extract_minimap_pos(plant.get("position", Vector3.ZERO))
		var col: Color = COLOR_NEUTRAL
		if contested:
			col = COLOR_AMBER
		elif owner_team == 0:
			col = COLOR_ALLY
		elif owner_team == 1:
			col = COLOR_ENEMY

		draw_circle(pos2d, 7.5, COLOR_OUTLINE)
		draw_circle(pos2d, 6.0, col)
		if font != null:
			draw_string(font, pos2d + Vector2(-3.5, 3.5), pid, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, COLOR_OUTLINE)

	# Unit dots
	for unit_item in _units:
		if not (unit_item is Dictionary):
			continue
		var unit: Dictionary = unit_item
		if not bool(unit.get("alive", true)):
			continue
		if bool(unit.get("is_player", false)):
			continue
		var team_id: int = int(unit.get("team_id", -1))
		# Enemies concealed inside chaff/disruptor smoke are hidden from the radar
		if team_id != 0 and bool(unit.get("concealed", false)):
			continue
		var pos2d: Vector2 = _extract_minimap_pos(unit.get("position", Vector3.ZERO))
		var col: Color = COLOR_ALLY if team_id == 0 else (COLOR_ENEMY if team_id == 1 else COLOR_NEUTRAL)
		draw_circle(pos2d, 3.5, COLOR_OUTLINE)
		draw_circle(pos2d, 2.5, col)

	# Player directional arrow (Godot 3D yaw=0 faces -Z -> up on minimap)
	var player_pt: Vector2 = world_to_minimap(_player_pos)
	var fwd := Vector2(-sin(_player_yaw), -cos(_player_yaw)).normalized()
	if fwd.length_squared() < 0.001:
		fwd = Vector2(0.0, -1.0)
	var right := Vector2(-fwd.y, fwd.x)
	var tip: Vector2 = player_pt + fwd * 7.5
	var left_wing: Vector2 = player_pt - fwd * 5.0 - right * 4.5
	var right_wing: Vector2 = player_pt - fwd * 5.0 + right * 4.5
	var arrow_pts := PackedVector2Array([tip, right_wing, left_wing])
	draw_colored_polygon(arrow_pts, COLOR_PLAYER)
	var outline_pts := PackedVector2Array([tip, right_wing, left_wing, tip])
	draw_polyline(outline_pts, COLOR_OUTLINE, 1.5)

	# Radar border
	draw_rect(radar_rect, COLOR_BORDER, false, 1.0)


func _extract_minimap_pos(pos_val: Variant) -> Vector2:
	if pos_val is Vector3:
		return world_to_minimap(pos_val)
	if pos_val is Vector2:
		return world_xz_to_minimap(pos_val)
	return world_xz_to_minimap(Vector2.ZERO)


func _build_frontline_spine_points() -> PackedVector2Array:
	var pts := PackedVector2Array()
	var f_core_pos: Variant = null
	var e_core_pos: Variant = null
	for core_item in _cores:
		if not (core_item is Dictionary):
			continue
		var t_id: int = int((core_item as Dictionary).get("team_id", -1))
		if t_id == 0:
			f_core_pos = (core_item as Dictionary).get("position", null)
		elif t_id == 1:
			e_core_pos = (core_item as Dictionary).get("position", null)

	var plant_entries: Array[Dictionary] = []
	for plant_item in _plants:
		if not (plant_item is Dictionary):
			continue
		var pd: Dictionary = plant_item as Dictionary
		var p2d: Vector2 = _extract_minimap_pos(pd.get("position", Vector3.ZERO))
		plant_entries.append({"id": str(pd.get("id", "")).to_upper(), "pos": p2d})
	plant_entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float((a["pos"] as Vector2).y) > float((b["pos"] as Vector2).y)
	)

	if f_core_pos != null:
		pts.append(_extract_minimap_pos(f_core_pos))
	for pe in plant_entries:
		pts.append(pe["pos"] as Vector2)
	if e_core_pos != null:
		pts.append(_extract_minimap_pos(e_core_pos))
	return pts


func _normalize_recon_sensors(sensors: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for item in sensors:
		if item is Dictionary:
			var d: Dictionary = item as Dictionary
			if bool(d.get("is_expired", false)):
				continue
			if d.has("alive") and not bool(d.get("alive", true)):
				continue
			var team_id: int = int(d.get("team_id", -1))
			if team_id != 0:
				continue
			var radius: float = float(d.get("radius", d.get("sensor_radius", 35.0)))
			out.append({
				"team_id": team_id,
				"position": d.get("position", Vector3.ZERO),
				"radius": radius,
			})
		elif item is Node3D and is_instance_valid(item):
			var node: Node3D = item as Node3D
			if "is_expired" in node and bool(node.get("is_expired")):
				continue
			if node.has_method("is_alive") and not bool(node.call("is_alive")):
				continue
			var team_id: int = int(node.get("team_id")) if "team_id" in node else -1
			if team_id != 0:
				continue
			var radius: float = float(node.get("sensor_radius")) if "sensor_radius" in node else 35.0
			out.append({
				"team_id": team_id,
				"position": node.global_position if node.is_inside_tree() else node.position,
				"radius": radius,
			})
	return out
