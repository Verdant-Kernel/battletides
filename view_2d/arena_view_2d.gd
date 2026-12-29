class_name ArenaView2D
extends Node2D
## Renders the Sunken Isles 260 m x 160 m arena strictly from WorldSnapshot / TeamSnapshot data.
## Draws sunlit sea, lanes, harbors, archipelago islands, structures, creeps, and pooled ShipView2D nodes.

var _islands: Array[Dictionary] = []
var _harbors: Dictionary = {}
var _structures: Array[Dictionary] = []
var _creeps: Array[Dictionary] = []
var _ship_views: Dictionary = {}
var _ships_layer: Node2D = null
var _effects_view: EffectsView2D = null

var _capsule_polys: Array[Dictionary] = []
var _lane_north_px: PackedVector2Array = PackedVector2Array()
var _lane_south_px: PackedVector2Array = PackedVector2Array()


func _ready() -> void:
	_ships_layer = get_node_or_null("ShipsLayer") as Node2D
	if _ships_layer == null:
		_ships_layer = Node2D.new()
		_ships_layer.name = "ShipsLayer"
		add_child(_ships_layer)

	_effects_view = get_node_or_null("EffectsView2D") as EffectsView2D
	if _effects_view == null:
		_effects_view = EffectsView2D.new()
		_effects_view.name = "EffectsView2D"
		_effects_view.z_index = 2
		add_child(_effects_view)
		var ships_idx: int = _ships_layer.get_index()
		move_child(_effects_view, ships_idx + 1)

	_cache_static_arena()
	queue_redraw()


func _cache_static_arena() -> void:
	var ppm: float = GameConstants.PIXELS_PER_METER
	_islands = ArenaLayout.get_islands()
	_harbors = ArenaLayout.get_harbors()
	if _structures.is_empty():
		_structures = ArenaLayout.get_initial_structures()

	_capsule_polys.clear()
	for isl in _islands:
		if String(isl.get("kind", "circle")) == "capsule":
			var center_px: Vector2 = (isl.get("pos", Vector2.ZERO) as Vector2) * ppm
			var radius_px: float = float(isl.get("radius", 8.0)) * ppm
			var half_len_px: float = float(isl.get("half_len", 6.0)) * ppm
			var angle: float = float(isl.get("angle", 0.0))
			_capsule_polys.append({
				"foam": _build_capsule_polygon(center_px, radius_px + 8.0, half_len_px, angle),
				"sand": _build_capsule_polygon(center_px, radius_px, half_len_px, angle),
				"foliage": _build_capsule_polygon(center_px, radius_px * 0.76, half_len_px, angle),
				"canopy": _build_capsule_polygon(center_px, radius_px * 0.50, half_len_px, angle),
			})
		else:
			_capsule_polys.append({})

	_lane_north_px = _scale_polyline(ArenaLayout.get_lane_waypoints(GameConstants.TEAM_CORAL, GameConstants.LANE_NORTH), ppm)
	_lane_south_px = _scale_polyline(ArenaLayout.get_lane_waypoints(GameConstants.TEAM_CORAL, GameConstants.LANE_SOUTH), ppm)


func render_snapshot(
	snapshot: Variant,
	local_ship_id: int = -1,
	events: Dictionary = {},
	is_remote_client: bool = false
) -> void:
	## Updates ArenaView2D, pooled ShipView2D nodes, and EffectsView2D strictly from snapshot/events.
	if _effects_view != null:
		_effects_view.set_remote_client_mode(is_remote_client)

	if snapshot == null:
		return

	var ships_arr: Array = []
	var structs_arr: Array = []
	var creeps_arr: Array = []

	if snapshot is Dictionary:
		ships_arr = snapshot.get("ships", [])
		structs_arr = snapshot.get("structures", [])
		creeps_arr = snapshot.get("creeps", [])
	else:
		ships_arr = snapshot.ships
		structs_arr = snapshot.structures
		creeps_arr = snapshot.creeps

	if not structs_arr.is_empty():
		_structures = []
		for st in structs_arr:
			_structures.append(st)

	_creeps = []
	for c in creeps_arr:
		_creeps.append(c)

	_sync_ship_views(ships_arr, local_ship_id)
	if _effects_view != null:
		_effects_view.update_from_snapshot(snapshot)
		if not events.is_empty():
			_effects_view.ingest_events(events)
	queue_redraw()


func set_remote_client_mode(enabled: bool) -> void:
	if _effects_view != null:
		_effects_view.set_remote_client_mode(enabled)


func ingest_events(events: Dictionary) -> void:
	if _effects_view != null and not events.is_empty():
		_effects_view.ingest_events(events)


func clear_effects() -> void:
	if _effects_view != null:
		_effects_view.clear_all()


func get_effects_view() -> EffectsView2D:
	return _effects_view


func _sync_ship_views(ships_arr: Array, local_ship_id: int) -> void:
	if _ships_layer == null:
		return

	var active_ids: Dictionary = {}
	for s_var in ships_arr:
		var s: Dictionary = s_var as Dictionary
		var sid: int = int(s.get("id", 0))
		if sid <= 0:
			continue
		active_ids[sid] = true

		var view: ShipView2D = _ship_views.get(sid, null) as ShipView2D
		if view == null:
			view = ShipView2D.new()
			view.name = "Ship_%d" % sid
			_ships_layer.add_child(view)
			_ship_views[sid] = view

		view.update_from_snapshot(s, sid == local_ship_id)

	var stale_ids: Array[int] = []
	for existing_id_var in _ship_views.keys():
		var existing_id: int = int(existing_id_var)
		if not active_ids.has(existing_id):
			stale_ids.append(existing_id)

	for stale_id in stale_ids:
		var stale_view: ShipView2D = _ship_views[stale_id] as ShipView2D
		if stale_view != null:
			stale_view.queue_free()
		_ship_views.erase(stale_id)


func _draw() -> void:
	var ppm: float = GameConstants.PIXELS_PER_METER
	var width_px: float = GameConstants.ARENA_WIDTH * ppm
	var height_px: float = GameConstants.ARENA_HEIGHT * ppm

	# Deep sea margin outside arena borders
	draw_rect(Rect2(-1200.0, -1200.0, width_px + 2400.0, height_px + 2400.0), Color("#0E4D59"), true)

	# Sunlit Turquoise Ocean inside 260 m x 160 m arena
	var arena_rect := Rect2(0.0, 0.0, width_px, height_px)
	draw_rect(arena_rect, GameConstants.UI_COLORS["sunlit_sea"], true)

	_draw_water_grid_and_highlights(width_px, height_px, ppm)
	_draw_sea_lanes()
	_draw_harbors(ppm)
	_draw_islands(ppm)
	_draw_structures(ppm)
	_draw_creeps(ppm)
	_draw_arena_border(arena_rect)


func _draw_water_grid_and_highlights(width_px: float, height_px: float, ppm: float) -> void:
	var grid_step_px: float = 20.0 * ppm
	var grid_color := Color("#25B4C4", 0.18)

	var x: float = grid_step_px
	while x < width_px:
		draw_line(Vector2(x, 0.0), Vector2(x, height_px), grid_color, 1.5)
		x += grid_step_px

	var y: float = grid_step_px
	while y < height_px:
		draw_line(Vector2(0.0, y), Vector2(width_px, y), grid_color, 1.5)
		y += grid_step_px

	# Subtle sunlit water wave streaks
	var wave_color := Color("#2CC7D6", 0.35)
	for row in range(1, 8):
		var wy: float = float(row) * 20.0 * ppm + 8.0 * ppm
		for col in range(1, 7):
			var wx: float = float(col) * 38.0 * ppm + (14.0 * ppm if row % 2 == 0 else 0.0)
			if wx + 12.0 * ppm < width_px and wy < height_px:
				draw_arc(Vector2(wx, wy), 10.0 * ppm, PI * 1.15, PI * 1.85, 12, wave_color, 3.0, true)


func _draw_sea_lanes() -> void:
	var lane_color := Color(1.0, 1.0, 1.0, 0.14)
	_draw_dashed_polyline(_lane_north_px, lane_color, 3.5, 28.0, 22.0)
	_draw_dashed_polyline(_lane_south_px, lane_color, 3.5, 28.0, 22.0)


func _draw_harbors(ppm: float) -> void:
	for team_id_var in _harbors.keys():
		var team_id: int = int(team_id_var)
		var harbor: Dictionary = _harbors[team_id]
		var center_px: Vector2 = (harbor.get("pos", Vector2.ZERO) as Vector2) * ppm
		var radius_px: float = float(harbor.get("radius", GameConstants.HARBOR_RADIUS)) * ppm
		var primary: Color = GameConstants.get_team_color(team_id, "primary")
		var accent: Color = GameConstants.get_team_color(team_id, "accent")

		# Soft harbor aura fill
		draw_circle(center_px, radius_px, Color(primary, 0.14))
		# Outer dashed repair boundary
		_draw_dashed_circle(center_px, radius_px, Color(accent, 0.65), 3.0, 36)
		# Harbor wooden pier / mooring hub
		draw_circle(center_px, 28.0, Color("#8B5A2B", 0.85))
		draw_arc(center_px, 28.0, 0.0, TAU, 24, Color("#3B2415"), 2.5, true)
		draw_arc(center_px, 14.0, 0.0, TAU, 18, accent, 2.0, true)


func _draw_islands(ppm: float) -> void:
	var foam_color := Color("#7AE7EE", 0.28)
	var sand_color := Color("#D9B382")
	var foliage_color := Color("#4A7C59")
	var canopy_color := Color("#3B6949")

	for i in range(_islands.size()):
		var isl: Dictionary = _islands[i]
		var kind: String = String(isl.get("kind", "circle"))
		if kind == "capsule" and i < _capsule_polys.size():
			var polys: Dictionary = _capsule_polys[i]
			draw_colored_polygon(polys["foam"], foam_color)
			draw_colored_polygon(polys["sand"], sand_color)
			_draw_closed_polyline(polys["sand"], Color("#B68D58"), 2.5)
			draw_colored_polygon(polys["foliage"], foliage_color)
			draw_colored_polygon(polys["canopy"], canopy_color)
		else:
			var center_px: Vector2 = (isl.get("pos", Vector2.ZERO) as Vector2) * ppm
			var radius_px: float = float(isl.get("radius", 7.0)) * ppm
			draw_circle(center_px, radius_px + 8.0, foam_color)
			draw_circle(center_px, radius_px, sand_color)
			draw_arc(center_px, radius_px, 0.0, TAU, 40, Color("#B68D58"), 2.5, true)
			draw_circle(center_px, radius_px * 0.76, foliage_color)
			draw_circle(center_px, radius_px * 0.50, canopy_color)


func _draw_structures(ppm: float) -> void:
	for st in _structures:
		var pos_px: Vector2 = (st.get("pos", Vector2.ZERO) as Vector2) * ppm
		var team: int = int(st.get("team", GameConstants.TEAM_NONE))
		var kind: int = int(st.get("kind", GameConstants.STRUCT_TOWER))
		var max_hp: float = maxf(float(st.get("max_hp", 1800.0)), 1.0)
		var hp: float = float(st.get("hp", max_hp))
		var primary: Color = GameConstants.get_team_color(team, "primary")
		var accent: Color = GameConstants.get_team_color(team, "accent")

		var rad_m: float = GameConstants.STRONGHOLD_RADIUS if kind == GameConstants.STRUCT_STRONGHOLD else GameConstants.TOWER_RADIUS
		var rad_px: float = rad_m * ppm

		if hp <= 0.0:
			draw_circle(pos_px, rad_px * 0.85, Color("#2A2F35", 0.75))
			draw_arc(pos_px, rad_px * 0.85, 0.0, TAU, 20, Color("#14171A"), 2.5, true)
			continue

		if kind == GameConstants.STRUCT_STRONGHOLD:
			var bastion := _regular_polygon(pos_px, rad_px, 8, PI / 8.0)
			draw_colored_polygon(bastion, Color("#495057"))
			_draw_closed_polyline(bastion, Color("#212529"), 3.0)
			var keep := _regular_polygon(pos_px, rad_px * 0.62, 8, PI / 8.0)
			draw_colored_polygon(keep, primary)
			_draw_closed_polyline(keep, accent, 2.5)
			draw_circle(pos_px, rad_px * 0.28, Color("#3B2415"))
			draw_circle(pos_px, rad_px * 0.16, accent)
		else:
			draw_circle(pos_px, rad_px, Color("#5C677D"))
			draw_arc(pos_px, rad_px, 0.0, TAU, 28, Color("#212529"), 2.8, true)
			draw_circle(pos_px, rad_px * 0.62, primary)
			draw_arc(pos_px, rad_px * 0.62, 0.0, TAU, 24, accent, 2.0, true)
			draw_circle(pos_px, rad_px * 0.24, Color("#1E1410"))

		# Structure HP bar
		var bar_w: float = rad_px * 2.1 if kind == GameConstants.STRUCT_STRONGHOLD else rad_px * 2.2
		var bar_h: float = 10.0 if kind == GameConstants.STRUCT_STRONGHOLD else 8.0
		var bar_top: float = pos_px.y - rad_px - 18.0
		var bg := Rect2(pos_px.x - bar_w * 0.5, bar_top, bar_w, bar_h)
		draw_rect(bg, Color("#141414", 0.92), true)
		var hp_ratio: float = clampf(hp / max_hp, 0.0, 1.0)
		draw_rect(Rect2(bg.position.x + 1.0, bg.position.y + 1.0, (bar_w - 2.0) * hp_ratio, bar_h - 2.0), primary, true)
		draw_rect(bg, Color("#B8860B") if kind == GameConstants.STRUCT_STRONGHOLD else Color("#0A0A0A"), false, 1.6)
		var font: Font = ThemeDB.fallback_font
		if font != null:
			var hp_lbl: String = "%d" % ceili(hp)
			draw_string(font, Vector2(pos_px.x - 60.0, bar_top - 3.0), hp_lbl, HORIZONTAL_ALIGNMENT_CENTER, 120.0, 11, Color("#F5EBE0", 0.95))


func _draw_creeps(ppm: float) -> void:
	for c in _creeps:
		if not bool(c.get("alive", true)):
			continue
		var hp: float = float(c.get("hp", GameConstants.CREEP_MAX_HP))
		if hp <= 0.0:
			continue
		var pos_px: Vector2 = (c.get("pos", Vector2.ZERO) as Vector2) * ppm
		var heading: float = float(c.get("heading", 0.0))
		var team: int = int(c.get("team", GameConstants.TEAM_CORAL))
		var max_hp: float = maxf(float(c.get("max_hp", GameConstants.CREEP_MAX_HP)), 1.0)
		var primary: Color = GameConstants.get_team_color(team, "primary")
		var accent: Color = GameConstants.get_team_color(team, "accent")

		var fwd: Vector2 = Vector2.from_angle(heading)
		var perp: Vector2 = Vector2(-fwd.y, fwd.x)
		var tri := PackedVector2Array([
			pos_px + fwd * 20.0,
			pos_px - fwd * 14.0 + perp * 12.0,
			pos_px - fwd * 14.0 - perp * 12.0,
		])
		draw_colored_polygon(tri, Color("#6D4C3D"))
		_draw_closed_polyline(tri, Color("#2B1A10"), 2.0)
		# Small team sail/gunwale crest
		var sail := PackedVector2Array([
			pos_px + fwd * 4.0 - perp * 9.0,
			pos_px + fwd * 9.0,
			pos_px + fwd * 4.0 + perp * 9.0,
			pos_px - fwd * 3.0,
		])
		draw_colored_polygon(sail, primary)
		_draw_closed_polyline(sail, accent, 1.2)

		var bar_w: float = 34.0
		var bg := Rect2(pos_px.x - bar_w * 0.5, pos_px.y - 25.0, bar_w, 5.0)
		draw_rect(bg, Color("#141414", 0.90), true)
		draw_rect(
			Rect2(bg.position.x + 0.5, bg.position.y + 0.5, (bar_w - 1.0) * clampf(hp / max_hp, 0.0, 1.0), 4.0),
			primary,
			true
		)
		draw_rect(bg, Color("#0A0A0A"), false, 1.0)


func _draw_arena_border(arena_rect: Rect2) -> void:
	draw_rect(arena_rect, Color("#3B2415"), false, 8.0)
	draw_rect(arena_rect, Color("#B8860B"), false, 2.5)


func _build_capsule_polygon(center: Vector2, radius: float, half_len: float, angle: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var axis: Vector2 = Vector2.from_angle(angle)
	var cap_a: Vector2 = center - axis * half_len
	var cap_b: Vector2 = center + axis * half_len
	var steps: int = 16
	for i in range(steps + 1):
		var a: float = angle - PI * 0.5 + PI * float(i) / float(steps)
		pts.append(cap_b + Vector2.from_angle(a) * radius)
	for i in range(steps + 1):
		var a: float = angle + PI * 0.5 + PI * float(i) / float(steps)
		pts.append(cap_a + Vector2.from_angle(a) * radius)
	return pts


func _regular_polygon(center: Vector2, radius: float, sides: int, angle_offset: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in range(sides):
		var a: float = angle_offset + TAU * float(i) / float(sides)
		pts.append(center + Vector2.from_angle(a) * radius)
	return pts


func _scale_polyline(src: PackedVector2Array, scale_val: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(src.size())
	for i in range(src.size()):
		out[i] = src[i] * scale_val
	return out


func _draw_closed_polyline(pts: PackedVector2Array, color: Color, width: float) -> void:
	if pts.size() < 2:
		return
	var closed := PackedVector2Array(pts)
	closed.append(pts[0])
	draw_polyline(closed, color, width, true)


func _draw_dashed_circle(center: Vector2, radius: float, color: Color, width: float, segments: int) -> void:
	for i in range(segments):
		if i % 2 == 0:
			var a0: float = TAU * float(i) / float(segments)
			var a1: float = TAU * float(i + 1) / float(segments)
			draw_arc(center, radius, a0, a1, 4, color, width, true)


func _draw_dashed_polyline(pts: PackedVector2Array, color: Color, width: float, dash_len: float, gap_len: float) -> void:
	if pts.size() < 2:
		return
	for i in range(pts.size() - 1):
		var p0: Vector2 = pts[i]
		var p1: Vector2 = pts[i + 1]
		var seg_vec: Vector2 = p1 - p0
		var total_len: float = seg_vec.length()
		if total_len <= 0.001:
			continue
		var dir: Vector2 = seg_vec / total_len
		var dist: float = 0.0
		while dist < total_len:
			var end_dist: float = minf(dist + dash_len, total_len)
			draw_line(p0 + dir * dist, p0 + dir * end_dist, color, width, true)
			dist += dash_len + gap_len
