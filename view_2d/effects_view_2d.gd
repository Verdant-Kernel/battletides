class_name EffectsView2D
extends Node2D
## Renders active projectiles (authoritative snapshots offline/host, or event-simulated on remote clients)
## and transient combat/ability VFX from drained events.
## Reads strictly snapshot Dictionaries, event payloads, and ArenaLayout geometry; zero SimWorld imports.

const MAX_TRANSIENT_VFX: int = 128
const MAX_CLIENT_PROJECTILES: int = 256

var remote_client_mode: bool = false

var _active_projectiles: Array[Dictionary] = []
var _client_projectiles: Array[Dictionary] = []
var _lightning_arcs: Array[Dictionary] = []
var _damage_popups: Array[Dictionary] = []
var _hit_bursts: Array[Dictionary] = []
var _ability_vfx: Array[Dictionary] = []
var _islands: Array[Dictionary] = []
var _pulse_time: float = 0.0


func _ready() -> void:
	_islands = ArenaLayout.get_islands()


func set_remote_client_mode(enabled: bool) -> void:
	if remote_client_mode == enabled:
		return
	remote_client_mode = enabled
	if remote_client_mode:
		_active_projectiles.clear()
	else:
		_client_projectiles.clear()
	queue_redraw()


func update_from_snapshot(snapshot: Variant) -> void:
	## Refreshes active projectile visuals from a WorldSnapshot, TeamSnapshot, or Dictionary.
	if remote_client_mode:
		queue_redraw()
		return

	_active_projectiles.clear()
	if snapshot == null:
		queue_redraw()
		return

	var proj_arr: Array = []
	if snapshot is Dictionary:
		proj_arr = snapshot.get("projectiles", [])
	else:
		proj_arr = snapshot.projectiles

	for p_var in proj_arr:
		if p_var is Dictionary:
			_active_projectiles.append(p_var)

	queue_redraw()


func ingest_events(events: Dictionary) -> void:
	## Queues transient VFX and (in remote_client_mode) visual projectiles from drained/remote events.
	if events.is_empty():
		return

	if _islands.is_empty():
		_islands = ArenaLayout.get_islands()

	var ppm: float = GameConstants.PIXELS_PER_METER

	var proj_events: Array = events.get("projectile_events", [])
	for ev_var in proj_events:
		if not (ev_var is Dictionary):
			continue
		var ev: Dictionary = ev_var
		var kind: int = int(ev.get("proj_kind", GameConstants.WEAPON_CANNON))
		var team: int = int(ev.get("team", GameConstants.TEAM_NONE))
		var origin_m: Vector2 = ev.get("origin", Vector2.ZERO) as Vector2
		var origin_px: Vector2 = origin_m * ppm
		var target_or_vel: Vector2 = ev.get("vel_or_target", Vector2.ZERO) as Vector2
		var chain_target_m: Vector2 = ev.get("chain_target", Vector2(-1.0, -1.0)) as Vector2

		# Muzzle flash at origin
		_push_capped(_hit_bursts, {
			"pos": origin_px,
			"kind": kind,
			"team": team,
			"radius_px": 10.0 if kind != GameConstants.PROJ_CREEP else 7.0,
			"t": 0.0,
			"duration": 0.14,
			"is_muzzle": true,
		}, MAX_TRANSIENT_VFX)

		if kind == GameConstants.WEAPON_COIL:
			var primary_px: Vector2 = target_or_vel * ppm
			_push_capped(_lightning_arcs, {
				"from": origin_px,
				"to": primary_px,
				"team": team,
				"is_chain": false,
				"t": 0.0,
				"duration": 0.24,
				"pts": _build_jagged_arc(origin_px, primary_px, 6, 12.0),
			}, MAX_TRANSIENT_VFX)
			if (
				chain_target_m.x >= 0.0
				and chain_target_m.y >= 0.0
				and chain_target_m.distance_squared_to(target_or_vel) > 0.01
			):
				var chain_px: Vector2 = chain_target_m * ppm
				_push_capped(_lightning_arcs, {
					"from": primary_px,
					"to": chain_px,
					"team": team,
					"is_chain": true,
					"t": 0.0,
					"duration": 0.26,
					"pts": _build_jagged_arc(primary_px, chain_px, 5, 10.0),
				}, MAX_TRANSIENT_VFX)
		elif remote_client_mode:
			_spawn_client_projectile(ev, kind, team, origin_m, target_or_vel)

	var dmg_events: Array = events.get("damage_events", [])
	for ev_var in dmg_events:
		if not (ev_var is Dictionary):
			continue
		var ev: Dictionary = ev_var
		var pos_m: Vector2 = ev.get("pos", Vector2.ZERO) as Vector2
		var pos_px: Vector2 = pos_m * ppm
		var dmg_hp: float = float(ev.get("dmg_hp", 0.0))
		var flags: int = int(ev.get("status_flags", 0))
		var bounty: int = int(ev.get("kill_bounty", 0))

		if remote_client_mode and (flags & GameConstants.STATUS_AOE) == 0 and (flags & GameConstants.STATUS_CHAIN) == 0:
			_expire_matching_client_projectile(pos_m)

		var mortar_aoe_m: float = float(GameConstants.WEAPONS[GameConstants.WEAPON_MORTAR].get("aoe_radius", 4.5))
		_push_capped(_hit_bursts, {
			"pos": pos_px,
			"flags": flags,
			"radius_px": mortar_aoe_m * ppm if (flags & GameConstants.STATUS_AOE) != 0 else 18.0,
			"t": 0.0,
			"duration": 0.34 if (flags & GameConstants.STATUS_AOE) != 0 else 0.22,
			"is_muzzle": false,
		}, MAX_TRANSIENT_VFX)

		if dmg_hp > 0.0 or bounty > 0:
			var label_text: String
			if dmg_hp <= 0.0:
				label_text = "+%dg" % bounty
			elif bounty > 0:
				label_text = "-%d (+%dg)" % [maxi(1, roundi(dmg_hp)), bounty]
			else:
				label_text = "-%d" % maxi(1, roundi(dmg_hp))

			var text_color: Color = Color("#F5EBE0")
			if (flags & GameConstants.STATUS_KILL) != 0 or bounty > 0:
				text_color = Color("#FFC107")
			elif (flags & GameConstants.STATUS_SLOWED) != 0:
				text_color = Color("#72EFDD")
			elif (flags & GameConstants.STATUS_CHAIN) != 0:
				text_color = Color("#79C0FF")
			elif (flags & GameConstants.STATUS_AOE) != 0:
				text_color = Color("#FF7B72")

			_push_capped(_damage_popups, {
				"pos": pos_px + Vector2(randf_range(-10.0, 10.0), -18.0),
				"text": label_text,
				"color": text_color,
				"scale": 1.15 if bounty > 0 else 1.0,
				"t": 0.0,
				"duration": 0.85,
			}, MAX_TRANSIENT_VFX)

	var ab_events: Array = events.get("ability_events", [])
	for ev_var in ab_events:
		if not (ev_var is Dictionary):
			continue
		var ev: Dictionary = ev_var
		var ab_id: int = int(ev.get("ability_id", 0))
		var origin_px: Vector2 = (ev.get("origin", Vector2.ZERO) as Vector2) * ppm
		var target_px: Vector2 = (ev.get("target", Vector2.ZERO) as Vector2) * ppm
		var dur: float = 0.45
		if ab_id == GameConstants.ABILITY_EVENT_TIDAL_ANCHOR:
			dur = 0.55
		elif ab_id == GameConstants.ABILITY_EVENT_RECALL_COMPLETE:
			dur = 0.65
		elif ab_id == GameConstants.ABILITY_EVENT_GALE_SURGE:
			dur = 0.38

		_push_capped(_ability_vfx, {
			"ability_id": ab_id,
			"origin": origin_px,
			"target": target_px,
			"t": 0.0,
			"duration": dur,
		}, MAX_TRANSIENT_VFX)

	queue_redraw()


func clear_all() -> void:
	_active_projectiles.clear()
	_client_projectiles.clear()
	_lightning_arcs.clear()
	_damage_popups.clear()
	_hit_bursts.clear()
	_ability_vfx.clear()
	queue_redraw()


func _process(delta: float) -> void:
	_pulse_time += delta
	var changed: bool = false

	if remote_client_mode:
		if _advance_client_projectiles(delta):
			changed = true
	elif not _active_projectiles.is_empty():
		changed = true

	if _advance_vfx_array(_lightning_arcs, delta):
		changed = true
	if _advance_vfx_array(_hit_bursts, delta):
		changed = true
	if _advance_vfx_array(_damage_popups, delta):
		changed = true
	if _advance_vfx_array(_ability_vfx, delta):
		changed = true

	if changed:
		queue_redraw()


func _draw() -> void:
	if remote_client_mode:
		_draw_projectile_list(_client_projectiles)
	else:
		_draw_projectile_list(_active_projectiles)
	_draw_ability_vfx()
	_draw_hit_bursts()
	_draw_lightning_arcs()
	_draw_damage_popups()


func _spawn_client_projectile(
	ev: Dictionary,
	kind: int,
	team: int,
	origin_m: Vector2,
	vel_or_target: Vector2
) -> void:
	var flight_t: float = float(ev.get("flight_t", 0.0))

	if kind == GameConstants.WEAPON_MORTAR:
		var mortar_spec: Dictionary = GameConstants.get_weapon(GameConstants.WEAPON_MORTAR)
		var duration_t: float = flight_t if flight_t > 0.01 else float(mortar_spec.get("flight_time", 1.40))
		var aoe_rad: float = float(mortar_spec.get("aoe_radius", 4.5))
		_push_capped(_client_projectiles, {
			"id": int(ev.get("proj_id", 0)),
			"team": team,
			"weapon_id": GameConstants.WEAPON_MORTAR,
			"origin": origin_m,
			"pos": origin_m,
			"vel": Vector2.ZERO,
			"target_pos": vel_or_target,
			"flight_t": 0.0,
			"duration_t": duration_t,
			"radius": aoe_rad,
			"is_lobbed": true,
		}, MAX_CLIENT_PROJECTILES)
		return

	var max_dur: float = flight_t
	if max_dur <= 0.01:
		var rng_m: float = 22.0
		var spd_m: float = 34.0
		if kind == GameConstants.WEAPON_HARPOON:
			var hspec: Dictionary = GameConstants.get_weapon(GameConstants.WEAPON_HARPOON)
			rng_m = float(hspec.get("range", 26.0))
			spd_m = float(hspec.get("proj_speed", 42.0))
		elif kind == GameConstants.PROJ_CREEP:
			rng_m = GameConstants.CREEP_RANGE
			spd_m = GameConstants.CREEP_PROJ_SPEED
		elif kind == GameConstants.PROJ_TOWER:
			rng_m = GameConstants.TOWER_RANGE
			spd_m = GameConstants.TOWER_PROJ_SPEED
		elif kind == GameConstants.PROJ_STRONGHOLD:
			rng_m = GameConstants.STRONGHOLD_RANGE
			spd_m = GameConstants.STRONGHOLD_PROJ_SPEED
		else:
			var cspec: Dictionary = GameConstants.get_weapon(GameConstants.WEAPON_CANNON)
			rng_m = float(cspec.get("range", 22.0))
			spd_m = float(cspec.get("proj_speed", 34.0))
		max_dur = rng_m / maxf(vel_or_target.length(), maxf(spd_m, 1.0))

	_push_capped(_client_projectiles, {
		"id": int(ev.get("proj_id", 0)),
		"team": team,
		"weapon_id": kind,
		"origin": origin_m,
		"pos": origin_m,
		"vel": vel_or_target,
		"target_pos": origin_m + vel_or_target * max_dur,
		"flight_t": 0.0,
		"duration_t": max_dur,
		"radius": 0.35,
		"is_lobbed": false,
	}, MAX_CLIENT_PROJECTILES)


func _advance_client_projectiles(delta: float) -> bool:
	if _client_projectiles.is_empty():
		return false

	var write_idx: int = 0
	for i in range(_client_projectiles.size()):
		var p: Dictionary = _client_projectiles[i]
		var t: float = float(p["flight_t"]) + delta
		var dur: float = maxf(float(p["duration_t"]), 0.01)
		p["flight_t"] = t

		if bool(p.get("is_lobbed", false)):
			var t_norm: float = clampf(t / dur, 0.0, 1.0)
			var origin_m: Vector2 = p["origin"]
			var target_m: Vector2 = p["target_pos"]
			p["pos"] = origin_m.lerp(target_m, t_norm)
			if t < dur:
				_client_projectiles[write_idx] = p
				write_idx += 1
		else:
			var prev_pos: Vector2 = p["pos"]
			var vel_m: Vector2 = p["vel"]
			var next_pos: Vector2 = prev_pos + vel_m * delta
			p["pos"] = next_pos

			var hit_island: bool = _segment_hits_any_island(prev_pos, next_pos)
			var in_bounds: bool = (
				next_pos.x >= 0.0
				and next_pos.x <= GameConstants.ARENA_WIDTH
				and next_pos.y >= 0.0
				and next_pos.y <= GameConstants.ARENA_HEIGHT
			)
			if t < dur and not hit_island and in_bounds:
				_client_projectiles[write_idx] = p
				write_idx += 1

	_client_projectiles.resize(write_idx)
	return true


func _expire_matching_client_projectile(pos_m: Vector2) -> void:
	var best_idx: int = -1
	var best_dist_sq: float = 4.5 * 4.5
	for i in range(_client_projectiles.size()):
		var p: Dictionary = _client_projectiles[i]
		if bool(p.get("is_lobbed", false)):
			continue
		var p_pos: Vector2 = p["pos"]
		var d_sq: float = p_pos.distance_squared_to(pos_m)
		if d_sq <= best_dist_sq:
			best_dist_sq = d_sq
			best_idx = i
	if best_idx >= 0:
		_client_projectiles.remove_at(best_idx)


func _draw_projectile_list(proj_list: Array[Dictionary]) -> void:
	var ppm: float = GameConstants.PIXELS_PER_METER
	for p in proj_list:
		var wid: int = int(p.get("weapon_id", GameConstants.WEAPON_NONE))
		if wid == GameConstants.WEAPON_NONE:
			wid = int(p.get("proj_kind", GameConstants.WEAPON_CANNON))
		var team: int = int(p.get("team", GameConstants.TEAM_NONE))
		var pos_px: Vector2 = (p.get("pos", Vector2.ZERO) as Vector2) * ppm
		var target_px: Vector2 = (p.get("target_pos", Vector2.ZERO) as Vector2) * ppm
		var flight_t: float = float(p.get("flight_t", 0.0))
		var duration_t: float = float(p.get("duration_t", 0.0))
		var rad_m: float = float(p.get("radius", 0.35))
		var primary: Color = GameConstants.get_team_color(team, "primary")
		var accent: Color = GameConstants.get_team_color(team, "accent")

		if wid == GameConstants.WEAPON_MORTAR:
			var aoe_rad_px: float = maxf(rad_m, 4.5) * ppm
			var t_norm: float = clampf(flight_t / maxf(duration_t, 0.01), 0.0, 1.0)
			var pulse: float = 0.55 + 0.35 * sin(_pulse_time * 14.0)

			# Pulsing 4.5 m landing ring telegraph at target_px
			draw_circle(target_px, aoe_rad_px, Color("#FF521B", 0.10 + 0.08 * t_norm))
			draw_circle(target_px, aoe_rad_px * t_norm, Color("#FFC107", 0.14))
			draw_arc(target_px, aoe_rad_px, 0.0, TAU, 36, Color("#FF521B", pulse), 2.4, true)
			draw_arc(target_px, aoe_rad_px * 0.92, 0.0, TAU * t_norm, 32, Color("#FFC107", 0.9), 2.8, true)
			# Crosshair tick at landing center
			draw_line(target_px + Vector2(-8.0, 0.0), target_px + Vector2(8.0, 0.0), Color("#FFC107", 0.8), 1.6, true)
			draw_line(target_px + Vector2(0.0, -8.0), target_px + Vector2(0.0, 8.0), Color("#FFC107", 0.8), 1.6, true)

			# Ground shadow + parabolic elevated mortar shell
			var arc_height: float = sin(t_norm * PI) * 90.0
			draw_circle(pos_px, 7.0, Color(0.0, 0.0, 0.0, 0.28))
			var shell_pos: Vector2 = pos_px + Vector2(0.0, -arc_height)
			draw_circle(shell_pos, 9.0, Color("#FF521B", 0.38))
			draw_circle(shell_pos, 6.0, Color("#2B1A10"))
			draw_arc(shell_pos, 6.0, 0.0, TAU, 16, Color("#FFC107"), 1.8, true)
			draw_circle(shell_pos + Vector2(-1.5, -1.5), 2.2, Color("#FFC107"))
		elif wid == GameConstants.WEAPON_HARPOON:
			var dir: Vector2 = (target_px - pos_px).normalized()
			if dir.length_squared() < 0.01:
				var vel_m: Vector2 = p.get("vel", Vector2.ZERO) as Vector2
				dir = vel_m.normalized() if vel_m.length_squared() > 0.01 else Vector2.RIGHT
			var tail: Vector2 = pos_px - dir * 24.0
			draw_line(tail, pos_px, Color("#00F5D4", 0.45), 5.0, true)
			draw_line(tail * 0.4 + pos_px * 0.6, pos_px + dir * 6.0, Color("#72EFDD"), 3.0, true)
			draw_circle(pos_px + dir * 4.0, 4.5, Color("#E0FBFC"))
		elif wid == GameConstants.WEAPON_COIL:
			draw_circle(pos_px, 7.5, Color("#79C0FF", 0.45))
			draw_circle(pos_px, 4.2, Color("#FFFFFF"))
		elif wid == GameConstants.PROJ_TOWER:
			draw_circle(pos_px, 8.5, Color(primary, 0.38))
			draw_circle(pos_px, 5.2, accent)
			draw_arc(pos_px, 5.2, 0.0, TAU, 14, Color("#141414"), 1.4, true)
		elif wid == GameConstants.PROJ_STRONGHOLD:
			draw_circle(pos_px, 11.0, Color(primary, 0.42))
			draw_circle(pos_px, 6.8, accent)
			draw_arc(pos_px, 6.8, 0.0, TAU, 16, Color("#141414"), 1.6, true)
		elif wid == GameConstants.PROJ_CREEP:
			draw_circle(pos_px, 4.5, Color(primary, 0.45))
			draw_circle(pos_px, 2.8, accent)
		else:
			# Standard Cannonball
			var dir: Vector2 = (target_px - pos_px).normalized()
			if dir.length_squared() < 0.01:
				var vel_m: Vector2 = p.get("vel", Vector2.ZERO) as Vector2
				dir = vel_m.normalized() if vel_m.length_squared() > 0.01 else Vector2.ZERO
			if dir.length_squared() > 0.01:
				draw_line(pos_px - dir * 12.0, pos_px, Color("#FFC107", 0.35), 3.2, true)
			draw_circle(pos_px, 6.0, Color(accent, 0.30))
			draw_circle(pos_px, 4.2, Color("#1E1410"))
			draw_arc(pos_px, 4.2, 0.0, TAU, 14, Color("#FFC107", 0.8), 1.2, true)


func _draw_lightning_arcs() -> void:
	for arc in _lightning_arcs:
		var t_norm: float = clampf(float(arc["t"]) / maxf(float(arc["duration"]), 0.01), 0.0, 1.0)
		var alpha: float = 1.0 - t_norm
		var pts: PackedVector2Array = arc["pts"]
		if pts.size() < 2:
			continue
		var outer_col: Color = Color("#79C0FF", 0.65 * alpha)
		var core_col: Color = Color("#FFFFFF", 0.95 * alpha)
		var width_outer: float = 4.5 if not bool(arc["is_chain"]) else 3.2
		var width_core: float = 2.0 if not bool(arc["is_chain"]) else 1.5
		draw_polyline(pts, outer_col, width_outer, true)
		draw_polyline(pts, core_col, width_core, true)
		var tip: Vector2 = pts[pts.size() - 1]
		draw_circle(tip, 8.0 * (1.0 - 0.5 * t_norm), Color("#79C0FF", 0.5 * alpha))


func _draw_hit_bursts() -> void:
	for b in _hit_bursts:
		var t_norm: float = clampf(float(b["t"]) / maxf(float(b["duration"]), 0.01), 0.0, 1.0)
		var alpha: float = 1.0 - t_norm
		var pos_px: Vector2 = b["pos"]
		var max_r: float = float(b["radius_px"])

		if bool(b.get("is_muzzle", false)):
			var team: int = int(b.get("team", GameConstants.TEAM_NONE))
			var col: Color = GameConstants.get_team_color(team, "accent")
			draw_circle(pos_px, max_r * (1.0 - 0.4 * t_norm), Color(col, 0.55 * alpha))
			continue

		var flags: int = int(b.get("flags", 0))
		if (flags & GameConstants.STATUS_AOE) != 0:
			var cur_r: float = lerpf(max_r * 0.25, max_r, t_norm)
			draw_circle(pos_px, cur_r, Color("#FF521B", 0.25 * alpha))
			draw_arc(pos_px, cur_r, 0.0, TAU, 32, Color("#FFC107", 0.85 * alpha), 3.0, true)
		elif (flags & GameConstants.STATUS_SLOWED) != 0:
			var cur_r: float = lerpf(6.0, 22.0, t_norm)
			draw_arc(pos_px, cur_r, 0.0, TAU, 20, Color("#72EFDD", 0.85 * alpha), 2.5, true)
			for i in range(6):
				var ang: float = TAU * float(i) / 6.0 + 0.3
				var d: Vector2 = Vector2.from_angle(ang)
				draw_line(pos_px + d * 4.0, pos_px + d * cur_r, Color("#E0FBFC", 0.8 * alpha), 1.8, true)
		elif (flags & GameConstants.STATUS_CHAIN) != 0:
			var cur_r: float = lerpf(5.0, 18.0, t_norm)
			draw_arc(pos_px, cur_r, 0.0, TAU, 16, Color("#79C0FF", 0.85 * alpha), 2.2, true)
		else:
			var cur_r: float = lerpf(4.0, 16.0, t_norm)
			draw_circle(pos_px, cur_r * 0.5, Color("#FFC107", 0.55 * alpha))
			draw_arc(pos_px, cur_r, 0.0, TAU, 16, Color("#FF6B35", 0.75 * alpha), 2.0, true)


func _draw_ability_vfx() -> void:
	var ppm: float = GameConstants.PIXELS_PER_METER
	for ab in _ability_vfx:
		var ab_id: int = int(ab["ability_id"])
		var origin_px: Vector2 = ab["origin"]
		var target_px: Vector2 = ab["target"]
		var t_norm: float = clampf(float(ab["t"]) / maxf(float(ab["duration"]), 0.01), 0.0, 1.0)
		var alpha: float = 1.0 - t_norm

		if ab_id == GameConstants.ABILITY_EVENT_GALE_SURGE:
			var dash_vec: Vector2 = target_px - origin_px
			var dir: Vector2 = dash_vec.normalized() if dash_vec.length_squared() > 1.0 else Vector2.RIGHT
			var perp: Vector2 = Vector2(-dir.y, dir.x)
			draw_line(origin_px, target_px, Color("#72EFDD", 0.55 * alpha), 10.0 * (1.0 - 0.5 * t_norm), true)
			draw_line(origin_px, target_px, Color("#F5EBE0", 0.80 * alpha), 3.5, true)
			for i in range(3):
				var frac: float = 0.2 + 0.3 * float(i)
				var p: Vector2 = origin_px.lerp(target_px, frac)
				draw_line(p - perp * 16.0, p + dir * 10.0, Color("#72EFDD", 0.75 * alpha), 2.4, true)
				draw_line(p + perp * 16.0, p + dir * 10.0, Color("#72EFDD", 0.75 * alpha), 2.4, true)
			draw_arc(origin_px, lerpf(16.0, 46.0, t_norm), 0.0, TAU, 24, Color("#F5EBE0", 0.6 * alpha), 2.5, true)
		elif ab_id == GameConstants.ABILITY_EVENT_TIDAL_ANCHOR:
			var max_rad: float = GameConstants.TIDAL_ANCHOR_AOE_RADIUS * ppm
			var cur_rad: float = lerpf(max_rad * 0.2, max_rad, t_norm)
			draw_circle(target_px, max_rad, Color("#1B9AAA", 0.16 * alpha))
			draw_arc(target_px, cur_rad, 0.0, TAU, 40, Color("#72EFDD", 0.90 * alpha), 4.5, true)
			draw_arc(target_px, max_rad, 0.0, TAU, 40, Color("#FFC107", 0.65 * alpha), 2.2, true)
			draw_line(target_px + Vector2(-14.0, 0.0), target_px + Vector2(14.0, 0.0), Color("#FFC107", alpha), 3.0, true)
			draw_line(target_px + Vector2(0.0, -14.0), target_px + Vector2(0.0, 14.0), Color("#FFC107", alpha), 3.0, true)
		elif ab_id == GameConstants.ABILITY_EVENT_RECALL_START:
			var r: float = lerpf(36.0, 20.0, t_norm)
			draw_arc(origin_px, r, t_norm * TAU, t_norm * TAU + PI * 1.4, 24, Color("#FFC107", 0.85 * alpha), 3.0, true)
		elif ab_id == GameConstants.ABILITY_EVENT_RECALL_COMPLETE:
			var r1: float = lerpf(18.0, 56.0, t_norm)
			draw_circle(origin_px, r1 * 0.5, Color("#72EFDD", 0.25 * alpha))
			draw_arc(origin_px, r1, 0.0, TAU, 28, Color("#FFC107", 0.85 * alpha), 3.2, true)
			draw_circle(target_px, r1 * 0.5, Color("#FFC107", 0.25 * alpha))
			draw_arc(target_px, r1, 0.0, TAU, 28, Color("#72EFDD", 0.85 * alpha), 3.2, true)
		elif ab_id == GameConstants.ABILITY_EVENT_RECALL_CANCEL:
			draw_arc(origin_px, 28.0, 0.0, TAU, 20, Color("#FF521B", 0.8 * alpha), 2.5, true)


func _draw_damage_popups() -> void:
	var font: Font = ThemeDB.fallback_font
	if font == null:
		return
	for pop in _damage_popups:
		var t_norm: float = clampf(float(pop["t"]) / maxf(float(pop["duration"]), 0.01), 0.0, 1.0)
		var alpha: float = clampf((1.0 - t_norm) * 1.3, 0.0, 1.0)
		var pos_px: Vector2 = (pop["pos"] as Vector2) + Vector2(0.0, -28.0 * t_norm)
		var col: Color = pop["color"]
		var font_size: int = roundi(14.0 * float(pop.get("scale", 1.0)))
		var text: String = String(pop["text"])
		var draw_pos := Vector2(pos_px.x - 60.0, pos_px.y)
		draw_string(font, draw_pos + Vector2(1.0, 1.0), text, HORIZONTAL_ALIGNMENT_CENTER, 120.0, font_size, Color(0.0, 0.0, 0.0, 0.85 * alpha))
		draw_string(font, draw_pos, text, HORIZONTAL_ALIGNMENT_CENTER, 120.0, font_size, Color(col.r, col.g, col.b, alpha))


func _segment_hits_any_island(from_m: Vector2, to_m: Vector2) -> bool:
	for isl in _islands:
		var kind: String = String(isl.get("kind", "circle"))
		var pos: Vector2 = isl.get("pos", Vector2.ZERO)
		var rad: float = float(isl.get("radius", 1.0))
		if kind == "capsule":
			var half_len: float = float(isl.get("half_len", 0.0))
			var angle: float = float(isl.get("angle", 0.0))
			var axis: Vector2 = Vector2.from_angle(angle)
			var mid: Vector2 = (from_m + to_m) * 0.5
			var proj: float = clampf((mid - pos).dot(axis), -half_len, half_len)
			var closest_spine: Vector2 = pos + axis * proj
			if _segment_hits_circle(from_m, to_m, closest_spine, rad):
				return true
			if _segment_hits_circle(from_m, to_m, pos - axis * half_len, rad):
				return true
			if _segment_hits_circle(from_m, to_m, pos + axis * half_len, rad):
				return true
		else:
			if _segment_hits_circle(from_m, to_m, pos, rad):
				return true
	return false


func _segment_hits_circle(a: Vector2, b: Vector2, center: Vector2, radius: float) -> bool:
	var ab: Vector2 = b - a
	var ab_len_sq: float = ab.length_squared()
	if ab_len_sq <= 1e-8:
		return a.distance_squared_to(center) <= radius * radius
	var t: float = clampf((center - a).dot(ab) / ab_len_sq, 0.0, 1.0)
	var closest: Vector2 = a + ab * t
	return closest.distance_squared_to(center) <= radius * radius


func _build_jagged_arc(from_px: Vector2, to_px: Vector2, segments: int, jitter: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	pts.append(from_px)
	var delta_vec: Vector2 = to_px - from_px
	var perp: Vector2 = Vector2(-delta_vec.y, delta_vec.x).normalized()
	if perp.length_squared() < 0.01:
		perp = Vector2.UP
	for i in range(1, segments):
		var frac: float = float(i) / float(segments)
		var offset: float = randf_range(-jitter, jitter)
		pts.append(from_px.lerp(to_px, frac) + perp * offset)
	pts.append(to_px)
	return pts


func _push_capped(arr: Array[Dictionary], item: Dictionary, cap: int) -> void:
	if arr.size() >= cap:
		arr.pop_front()
	arr.append(item)


func _advance_vfx_array(arr: Array[Dictionary], delta: float) -> bool:
	if arr.is_empty():
		return false
	var write_idx: int = 0
	for i in range(arr.size()):
		var entry: Dictionary = arr[i]
		entry["t"] = float(entry["t"]) + delta
		if float(entry["t"]) < float(entry["duration"]):
			arr[write_idx] = entry
			write_idx += 1
	arr.resize(write_idx)
	return true
