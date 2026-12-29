class_name ShipView2D
extends Node2D
## Procedural top-down 2D warship renderer driven strictly by snapshot Dictionaries.
## Draws distinct Zephyr Sloop and Ironclad Brig silhouettes, team colors, wakes, and HUD bars.

var ship_id: int = 0

var _team: int = GameConstants.TEAM_CORAL
var _hull_id: int = GameConstants.HULL_SLOOP
var _heading: float = 0.0
var _speed: float = 0.0
var _hp: float = 900.0
var _max_hp: float = 900.0
var _alive: bool = true
var _docked: bool = false
var _recall_channel: float = 0.0
var _slow_pct: float = 0.0
var _slow_t: float = 0.0
var _weapons: Array = []
var _is_local: bool = false
var _wake_phase: float = 0.0
var _radius_px: float = 2.4 * GameConstants.PIXELS_PER_METER


func update_from_snapshot(snap: Dictionary, is_local: bool = false) -> void:
	## Updates visual state from a single ShipState snapshot dictionary.
	ship_id = int(snap.get("id", 0))
	_team = int(snap.get("team", GameConstants.TEAM_CORAL))
	_hull_id = int(snap.get("hull_id", GameConstants.HULL_SLOOP))
	_heading = float(snap.get("heading", 0.0))
	var vel_m: Vector2 = snap.get("vel", Vector2.ZERO)
	_speed = vel_m.length()
	_hp = float(snap.get("hp", 0.0))
	_max_hp = maxf(float(snap.get("max_hp", 1.0)), 1.0)
	_alive = bool(snap.get("alive", true))
	_docked = bool(snap.get("docked", false))
	_recall_channel = float(snap.get("recall_channel", 0.0))
	_slow_pct = float(snap.get("slow_pct", 0.0))
	_slow_t = float(snap.get("slow_t", 0.0))
	_weapons = snap.get("weapons", [])
	_is_local = is_local

	var pos_m: Vector2 = snap.get("pos", Vector2.ZERO)
	position = pos_m * GameConstants.PIXELS_PER_METER
	rotation = 0.0
	visible = _alive

	var hull_spec: Dictionary = GameConstants.get_hull(_hull_id)
	_radius_px = float(hull_spec.get("radius", 2.4)) * GameConstants.PIXELS_PER_METER
	queue_redraw()


func _process(delta: float) -> void:
	if not visible:
		return
	_wake_phase += delta * (3.5 + _speed * 0.45)
	queue_redraw()


func _draw() -> void:
	if not _alive:
		return

	var primary: Color = GameConstants.get_team_color(_team, "primary")
	var secondary: Color = GameConstants.get_team_color(_team, "secondary")
	var accent: Color = GameConstants.get_team_color(_team, "accent")

	# Weapon 360° range rings for local player ship
	if _is_local:
		_draw_weapon_range_rings()
		draw_arc(Vector2.ZERO, _radius_px * 1.32, 0.0, TAU, 32, Color(accent, 0.42), 2.0, true)

	# Docked golden rim + soft harbor repair aura
	if _docked:
		var pulse: float = 0.45 + 0.25 * sin(_wake_phase * 1.2)
		draw_arc(Vector2.ZERO, _radius_px * 1.24, 0.0, TAU, 32, Color("#FFC107", 0.78), 2.8, true)
		draw_arc(Vector2.ZERO, _radius_px * 1.12, 0.0, TAU, 28, Color("#72EFDD", pulse), 2.0, true)

	# Harbor Recall circular channel progress ring around ship
	if _recall_channel > 0.0:
		var rec_ratio: float = clampf(_recall_channel / GameConstants.RECALL_CHANNEL_TIME, 0.0, 1.0)
		var ring_r: float = _radius_px * 1.46
		draw_arc(Vector2.ZERO, ring_r, 0.0, TAU, 36, Color("#3B2415", 0.45), 4.0, true)
		draw_arc(Vector2.ZERO, ring_r, -PI * 0.5, -PI * 0.5 + TAU * rec_ratio, 36, Color("#FFC107", 0.92), 3.6, true)
		draw_arc(Vector2.ZERO, ring_r + 3.5, -PI * 0.5, -PI * 0.5 + TAU * rec_ratio, 36, Color("#72EFDD", 0.75), 1.8, true)

	# Rotate canvas transform for hull, wake, and sails
	draw_set_transform(Vector2.ZERO, _heading, Vector2.ONE)
	_draw_wake()
	if _hull_id == GameConstants.HULL_BRIG:
		_draw_brig(primary, secondary, accent)
	else:
		_draw_sloop(primary, secondary, accent)

	# Slow frost tint overlay & icy crystal ring
	if _slow_t > 0.0:
		draw_circle(Vector2.ZERO, _radius_px * 0.88, Color("#72EFDD", 0.22))
		draw_arc(Vector2.ZERO, _radius_px * 1.02, 0.0, TAU, 24, Color("#A8F9FF", 0.75), 2.2, true)
		for i in range(4):
			var ang: float = float(i) * PI * 0.5 + 0.4
			var dir_v: Vector2 = Vector2.from_angle(ang)
			draw_line(dir_v * (_radius_px * 0.72), dir_v * (_radius_px * 1.14), Color("#E0FBFC", 0.85), 2.0, true)

	# Reset transform so floating HP bar and indicators stay upright
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	_draw_health_bar(primary, secondary, accent)


func _draw_weapon_range_rings() -> void:
	if _weapons.is_empty():
		return
	var drawn_wid: Dictionary = {}
	var ppm: float = GameConstants.PIXELS_PER_METER
	for wid_var in _weapons:
		var wid: int = int(wid_var)
		if wid == GameConstants.WEAPON_NONE or drawn_wid.has(wid):
			continue
		drawn_wid[wid] = true
		var spec: Dictionary = GameConstants.get_weapon(wid)
		var range_m: float = float(spec.get("range", 0.0))
		if range_m <= 0.0:
			continue
		var ring_col: Color = Color("#F5EBE0", 0.14)
		if wid == GameConstants.WEAPON_MORTAR:
			ring_col = Color("#FFC107", 0.11)
		elif wid == GameConstants.WEAPON_HARPOON:
			ring_col = Color("#72EFDD", 0.15)
		elif wid == GameConstants.WEAPON_COIL:
			ring_col = Color("#79C0FF", 0.16)
		_draw_dashed_circle(Vector2.ZERO, range_m * ppm, ring_col, 1.5, 48)


func _draw_dashed_circle(center: Vector2, radius: float, color: Color, width: float, segments: int) -> void:
	for i in range(segments):
		if i % 2 == 0:
			var a0: float = TAU * float(i) / float(segments)
			var a1: float = TAU * float(i + 1) / float(segments)
			draw_arc(center, radius, a0, a1, 3, color, width, true)


func _draw_wake() -> void:
	var hull_spec: Dictionary = GameConstants.get_hull(_hull_id)
	var top_speed: float = maxf(float(hull_spec.get("top_speed", 13.5)), 1.0)
	var speed_ratio: float = clampf(_speed / top_speed, 0.0, 1.25)
	if speed_ratio < 0.04:
		return

	var stern_x: float = -_radius_px * 0.65
	var wake_len: float = _radius_px * (0.75 + 1.45 * speed_ratio)
	var half_w: float = _radius_px * (0.34 if _hull_id == GameConstants.HULL_SLOOP else 0.46)
	var ripple: float = sin(_wake_phase) * 2.5 * speed_ratio
	var alpha: float = clampf(0.18 + 0.34 * speed_ratio, 0.0, 0.55)

	# Outer V-shaped foam wake
	var outer_wake := PackedVector2Array([
		Vector2(stern_x, -half_w * 0.72),
		Vector2(stern_x - wake_len, -half_w * 1.45 - ripple),
		Vector2(stern_x - wake_len * 0.85, 0.0),
		Vector2(stern_x - wake_len, half_w * 1.45 + ripple),
		Vector2(stern_x, half_w * 0.72),
	])
	draw_colored_polygon(outer_wake, Color(1.0, 1.0, 1.0, alpha * 0.65))

	# Inner bright center wake ribbon
	var inner_wake := PackedVector2Array([
		Vector2(stern_x + 2.0, -half_w * 0.32),
		Vector2(stern_x - wake_len * 0.62, -half_w * 0.52 + ripple * 0.5),
		Vector2(stern_x - wake_len * 0.62, half_w * 0.52 - ripple * 0.5),
		Vector2(stern_x + 2.0, half_w * 0.32),
	])
	draw_colored_polygon(inner_wake, Color(1.0, 1.0, 1.0, alpha))


func _draw_sloop(primary: Color, _secondary: Color, accent: Color) -> void:
	# Sleek narrow wooden hull (Zephyr Sloop)
	var hull_pts := PackedVector2Array([
		Vector2(-26.0, -10.5),
		Vector2(6.0, -13.0),
		Vector2(24.0, -7.5),
		Vector2(37.0, 0.0),
		Vector2(24.0, 7.5),
		Vector2(6.0, 13.0),
		Vector2(-26.0, 10.5),
		Vector2(-29.0, 0.0),
	])
	draw_colored_polygon(hull_pts, Color("#8B5A2B"))
	_draw_closed_polyline(hull_pts, Color("#3B2415"), 2.2)

	# Inner deck planks highlight
	var deck_pts := PackedVector2Array([
		Vector2(-21.0, -6.5),
		Vector2(10.0, -8.0),
		Vector2(28.0, 0.0),
		Vector2(10.0, 8.0),
		Vector2(-21.0, 6.5),
	])
	draw_colored_polygon(deck_pts, Color("#A47148"))

	# Bowsprit / heading needle
	draw_line(Vector2(32.0, 0.0), Vector2(43.0, 0.0), Color("#3B2415"), 2.5, true)
	draw_colored_polygon(
		PackedVector2Array([Vector2(38.0, -3.5), Vector2(46.0, 0.0), Vector2(38.0, 3.5)]),
		accent
	)

	# Single curved lateen sail
	var sail_pts := PackedVector2Array([
		Vector2(-4.0, -21.0),
		Vector2(10.0, -9.0),
		Vector2(14.0, 0.0),
		Vector2(10.0, 9.0),
		Vector2(-4.0, 21.0),
		Vector2(-1.0, 0.0),
	])
	draw_colored_polygon(sail_pts, primary)
	_draw_closed_polyline(sail_pts, accent, 1.8)

	# Mast & yardarm
	draw_line(Vector2(-3.0, -21.0), Vector2(-3.0, 21.0), Color("#3B2415"), 2.2, true)
	draw_circle(Vector2(0.0, 0.0), 3.2, Color("#3B2415"))


func _draw_brig(primary: Color, secondary: Color, accent: Color) -> void:
	# Broad armored hull (Ironclad Brig)
	var hull_pts := PackedVector2Array([
		Vector2(-35.0, -18.0),
		Vector2(-6.0, -22.5),
		Vector2(22.0, -18.5),
		Vector2(39.0, -8.0),
		Vector2(43.0, 0.0),
		Vector2(39.0, 8.0),
		Vector2(22.0, 18.5),
		Vector2(-6.0, 22.5),
		Vector2(-35.0, 18.0),
		Vector2(-38.0, 0.0),
	])
	draw_colored_polygon(hull_pts, Color("#4A3B32"))
	_draw_closed_polyline(hull_pts, Color("#1E1410"), 2.8)

	# Armored deck & gunwale trim
	var deck_pts := PackedVector2Array([
		Vector2(-29.0, -13.0),
		Vector2(16.0, -13.5),
		Vector2(32.0, 0.0),
		Vector2(16.0, 13.5),
		Vector2(-29.0, 13.0),
	])
	draw_colored_polygon(deck_pts, Color("#634F43"))
	draw_line(Vector2(-24.0, -13.5), Vector2(18.0, -13.5), secondary, 2.0, true)
	draw_line(Vector2(-24.0, 13.5), Vector2(18.0, 13.5), secondary, 2.0, true)

	# Iron ram prow at bow
	var ram_pts := PackedVector2Array([
		Vector2(35.0, -9.5),
		Vector2(52.0, 0.0),
		Vector2(35.0, 9.5),
		Vector2(40.0, 0.0),
	])
	draw_colored_polygon(ram_pts, Color("#8D99AE"))
	_draw_closed_polyline(ram_pts, Color("#D8E2DC"), 1.5)

	# Aft square sail (mainmast)
	var aft_sail := PackedVector2Array([
		Vector2(-18.0, -24.0),
		Vector2(-8.0, -22.0),
		Vector2(-5.0, 0.0),
		Vector2(-8.0, 22.0),
		Vector2(-18.0, 24.0),
		Vector2(-14.0, 0.0),
	])
	draw_colored_polygon(aft_sail, primary)
	_draw_closed_polyline(aft_sail, accent, 1.8)
	draw_line(Vector2(-15.0, -25.0), Vector2(-15.0, 25.0), Color("#1E1410"), 2.4, true)
	draw_circle(Vector2(-14.0, 0.0), 3.4, Color("#1E1410"))

	# Fore square sail (foremast)
	var fore_sail := PackedVector2Array([
		Vector2(10.0, -20.0),
		Vector2(19.0, -18.5),
		Vector2(22.0, 0.0),
		Vector2(19.0, 18.5),
		Vector2(10.0, 20.0),
		Vector2(13.5, 0.0),
	])
	draw_colored_polygon(fore_sail, primary)
	_draw_closed_polyline(fore_sail, accent, 1.8)
	draw_line(Vector2(12.5, -21.0), Vector2(12.5, 21.0), Color("#1E1410"), 2.4, true)
	draw_circle(Vector2(13.0, 0.0), 3.2, Color("#1E1410"))


func _draw_health_bar(primary: Color, secondary: Color, accent: Color) -> void:
	var bar_w: float = 64.0 if _hull_id == GameConstants.HULL_SLOOP else 78.0
	var bar_h: float = 7.0
	var top_y: float = -_radius_px - 20.0
	var bg_rect := Rect2(-bar_w * 0.5, top_y, bar_w, bar_h)

	draw_rect(bg_rect, Color("#141414", 0.9), true)
	var hp_ratio: float = clampf(_hp / _max_hp, 0.0, 1.0)
	var fill_color: Color = primary if _team == GameConstants.TEAM_CORAL else secondary
	if hp_ratio > 0.0:
		var fill_rect := Rect2(-bar_w * 0.5 + 1.0, top_y + 1.0, (bar_w - 2.0) * hp_ratio, bar_h - 2.0)
		draw_rect(fill_rect, fill_color, true)
	draw_rect(bg_rect, Color("#0A0A0A"), false, 1.4)

	# Recall channel progress bar directly underneath HP bar
	if _recall_channel > 0.0:
		var rec_ratio: float = clampf(_recall_channel / GameConstants.RECALL_CHANNEL_TIME, 0.0, 1.0)
		var rec_bg := Rect2(-bar_w * 0.5, top_y + bar_h + 2.0, bar_w, 4.0)
		draw_rect(rec_bg, Color("#141414", 0.85), true)
		draw_rect(
			Rect2(-bar_w * 0.5 + 0.5, top_y + bar_h + 2.5, (bar_w - 1.0) * rec_ratio, 3.0),
			Color("#72EFDD"),
			true
		)

	# Docked status diamond marker above HP bar
	if _docked:
		var marker_y: float = top_y - 7.0
		var diamond := PackedVector2Array([
			Vector2(0.0, marker_y - 4.5),
			Vector2(4.5, marker_y),
			Vector2(0.0, marker_y + 4.5),
			Vector2(-4.5, marker_y),
		])
		draw_colored_polygon(diamond, accent)


func _draw_closed_polyline(pts: PackedVector2Array, color: Color, width: float) -> void:
	if pts.size() < 2:
		return
	var closed := PackedVector2Array(pts)
	closed.append(pts[0])
	draw_polyline(closed, color, width, true)
