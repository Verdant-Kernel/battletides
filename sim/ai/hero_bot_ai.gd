@tool
class_name HeroBotAI
extends RefCounted
## Pure simulation finite-state-machine AI for hero bots (M4).
## Drives deterministic lane assignment, obstacle-avoiding steering, combat skirmishing,
## solo tower-aggro avoidance, retreat + Harbor Recall, and docked preset shop purchases.

enum BotState {
	LANING,
	SKIRMISH,
	RETREAT,
	HARBOR_DOCKED,
}

const RETREAT_HP_RATIO: float = 0.30
const SKIRMISH_HP_RATIO: float = 0.35
const DOCKED_HEAL_EXIT_RATIO: float = 0.85

const SKIRMISH_AGGRO_RANGE_M: float = 28.0
const AIM_SCAN_RANGE_M: float = 24.0
const CREEP_TANK_RADIUS_M: float = 22.0
const RECALL_SAFE_ENEMY_DIST_M: float = 26.0
const RECALL_OUT_OF_COMBAT_SEC: float = 1.5
const SLOOP_RETREAT_THREAT_DIST_M: float = 24.0

const PROBE_LOOKAHEAD_M: float = 10.0
const OBSTACLE_CLEARANCE_PAD_M: float = 6.0
const WAYPOINT_ADVANCE_DIST_M: float = 8.0

const SLOOP_PRESET: Array[int] = [
	GameConstants.WEAPON_CANNON,
	GameConstants.WEAPON_HARPOON,
	GameConstants.WEAPON_COIL,
	GameConstants.WEAPON_MORTAR,
]

const BRIG_PRESET: Array[int] = [
	GameConstants.WEAPON_CANNON,
	GameConstants.WEAPON_MORTAR,
	GameConstants.WEAPON_CANNON,
	GameConstants.WEAPON_COIL,
]

var _bot_states: Dictionary = {} # ship_id -> BotState
var _bot_lanes: Dictionary = {} # ship_id -> int (LANE_NORTH or LANE_SOUTH)
var _cmd_seq: Dictionary = {} # ship_id -> int
var _orbit_signs: Dictionary = {} # ship_id -> float (+1.0 or -1.0)
var _avoid_signs: Dictionary = {} # ship_id -> float (+1.0 or -1.0)
var _islands_cache: Array[Dictionary] = []
var _harbors_cache: Dictionary = {}


func _init() -> void:
	_islands_cache = ArenaLayout.get_islands()
	_harbors_cache = ArenaLayout.get_harbors()


func reset() -> void:
	## Clears per-match bot FSM tracking state.
	_bot_states.clear()
	_bot_lanes.clear()
	_cmd_seq.clear()
	_orbit_signs.clear()
	_avoid_signs.clear()


func get_bot_state(ship_id: int) -> int:
	return int(_bot_states.get(ship_id, BotState.LANING))


func get_bot_lane(ship_id: int) -> int:
	return int(_bot_lanes.get(ship_id, GameConstants.LANE_NORTH))


func compute_command(
	ship: ShipState,
	world: WorldState,
	spatial: SpatialGrid2D,
	_dt: float
) -> PlayerCommand:
	## Evaluates the bot's FSM and emits a PlayerCommand for the current fixed tick.
	if ship == null:
		return PlayerCommand.new()

	var seq: int = int(_cmd_seq.get(ship.id, 0)) + 1
	_cmd_seq[ship.id] = seq

	var lane: int = posmod(ship.slot_idx, 2)
	_bot_lanes[ship.id] = lane

	if not _orbit_signs.has(ship.id):
		_orbit_signs[ship.id] = 1.0 if posmod(ship.id, 2) == 0 else -1.0

	if not ship.alive or world == null:
		_bot_states[ship.id] = BotState.LANING
		return PlayerCommand.new(seq, Vector2.ZERO, Vector2.ZERO, 0)

	if _islands_cache.is_empty():
		_islands_cache = ArenaLayout.get_islands()
	if _harbors_cache.is_empty():
		_harbors_cache = ArenaLayout.get_harbors()

	var hp_ratio: float = ship.hp / maxf(ship.max_hp, 1.0)
	var state: int = int(_bot_states.get(ship.id, BotState.LANING))
	var nearest_enemy_hero: ShipState = _find_nearest_enemy_hero(ship, world, SKIRMISH_AGGRO_RANGE_M)
	var inside_untanked_struct: WorldState.StructureState = _find_untanked_enemy_structure_threatening(
		ship.pos,
		0.0,
		ship.team,
		world
	)

	# State transitions with HP hysteresis and solo-tower safety.
	if state == BotState.HARBOR_DOCKED:
		if hp_ratio >= DOCKED_HEAL_EXIT_RATIO:
			state = BotState.LANING
		elif not ship.docked:
			state = BotState.RETREAT
	elif hp_ratio < RETREAT_HP_RATIO:
		state = BotState.HARBOR_DOCKED if ship.docked else BotState.RETREAT
	elif state == BotState.RETREAT:
		if ship.docked:
			state = BotState.LANING if hp_ratio >= DOCKED_HEAL_EXIT_RATIO else BotState.HARBOR_DOCKED
	else:
		# LANING <-> SKIRMISH
		if inside_untanked_struct != null:
			state = BotState.LANING
		elif (
			hp_ratio >= SKIRMISH_HP_RATIO
			and nearest_enemy_hero != null
			and _is_enemy_hero_safe_to_engage(ship, nearest_enemy_hero, world)
		):
			state = BotState.SKIRMISH
		else:
			state = BotState.LANING

	_bot_states[ship.id] = state

	var steer_vec: Vector2 = Vector2.ZERO
	var aim_vec: Vector2 = Vector2.ZERO
	var ability_mask: int = 0

	match state:
		BotState.HARBOR_DOCKED:
			var harbor_pos: Vector2 = _get_allied_harbor_pos(ship.team)
			var to_center: Vector2 = harbor_pos - ship.pos
			if to_center.length() > 4.0:
				steer_vec = to_center.normalized() * 0.5
			aim_vec = _compute_nearest_enemy_aim(ship, world, AIM_SCAN_RANGE_M)

		BotState.RETREAT:
			var harbor_pos: Vector2 = _get_allied_harbor_pos(ship.team)
			if ship.recall_channel > 0.0:
				steer_vec = Vector2.ZERO
				aim_vec = _compute_nearest_enemy_aim(ship, world, AIM_SCAN_RANGE_M)
			else:
				var desired_retreat_dir: Vector2 = (harbor_pos - ship.pos).normalized() if ship.pos.distance_squared_to(harbor_pos) > 1e-4 else Vector2.ZERO
				var safe_retreat_dir: Vector2 = _avoid_obstacles(ship, desired_retreat_dir, harbor_pos, world, spatial)
				steer_vec = safe_retreat_dir
				aim_vec = safe_retreat_dir

				var nearest_threat_dist: float = _nearest_enemy_hero_or_struct_distance(ship, world)
				var out_of_combat_ok: bool = (world.match_time - ship.last_damaged_by_hero_or_struct_t) > RECALL_OUT_OF_COMBAT_SEC
				if (
					nearest_threat_dist > RECALL_SAFE_ENEMY_DIST_M
					and out_of_combat_ok
					and ship.recall_cd <= 0.0
					and ship.recall_channel <= 0.0
					and not ship.docked
					and (ship.prev_ability_mask & GameConstants.ABILITY_MASK_RECALL) == 0
				):
					ability_mask |= GameConstants.ABILITY_MASK_RECALL
				elif (
					ship.hull_id == GameConstants.HULL_SLOOP
					and ship.hull_cd <= 0.0
					and nearest_threat_dist <= SLOOP_RETREAT_THREAT_DIST_M
					and (ship.prev_ability_mask & GameConstants.ABILITY_MASK_HULL) == 0
				):
					ability_mask |= GameConstants.ABILITY_MASK_HULL

		BotState.SKIRMISH:
			if nearest_enemy_hero == null:
				steer_vec = _compute_lane_steer(ship, lane, world, spatial)
				aim_vec = _compute_nearest_enemy_aim(ship, world, AIM_SCAN_RANGE_M)
			else:
				var to_target: Vector2 = nearest_enemy_hero.pos - ship.pos
				var dist: float = to_target.length()
				var dir_to_target: Vector2 = to_target / maxf(dist, 1e-4)
				var orbit_sign: float = float(_orbit_signs.get(ship.id, 1.0))
				var perp: Vector2 = Vector2(-dir_to_target.y, dir_to_target.x) * orbit_sign

				var min_pref: float = 16.0 if ship.hull_id == GameConstants.HULL_SLOOP else 12.0
				var max_pref: float = 20.0 if ship.hull_id == GameConstants.HULL_SLOOP else 16.0

				var desired_dir: Vector2
				if dist > max_pref:
					desired_dir = (dir_to_target * 0.85 + perp * 0.35).normalized()
				elif dist < min_pref:
					desired_dir = (-dir_to_target * 0.75 + perp * 0.65).normalized()
				else:
					desired_dir = perp

				# Keep outside untanked enemy tower/stronghold ranges while skirmishing.
				desired_dir = _apply_tower_safety_bias(ship, desired_dir, world)
				var goal_pt: Vector2 = ship.pos + desired_dir * 14.0
				var safe_dir: Vector2 = _avoid_obstacles(ship, desired_dir, goal_pt, world, spatial)
				steer_vec = safe_dir

				var target_aim: Vector2 = to_target.limit_length(10.0) / 10.0
				aim_vec = target_aim

				if ship.hull_cd <= 0.0 and (ship.prev_ability_mask & GameConstants.ABILITY_MASK_HULL) == 0:
					if ship.hull_id == GameConstants.HULL_BRIG and dist <= GameConstants.TIDAL_ANCHOR_CAST_RANGE:
						ability_mask |= GameConstants.ABILITY_MASK_HULL
					elif ship.hull_id == GameConstants.HULL_SLOOP and dist >= 14.0 and dist <= 22.0:
						if hp_ratio < 0.45:
							aim_vec = safe_dir
						ability_mask |= GameConstants.ABILITY_MASK_HULL

		BotState.LANING:
			steer_vec = _compute_lane_steer(ship, lane, world, spatial)
			aim_vec = _compute_nearest_enemy_aim(ship, world, AIM_SCAN_RANGE_M)
			if aim_vec.length_squared() <= 1e-6 and steer_vec.length_squared() > 1e-6:
				aim_vec = steer_vec.normalized()

	return PlayerCommand.new(seq, steer_vec.limit_length(1.0), aim_vec.limit_length(1.0), ability_mask)


func try_harbor_shop(ship: ShipState) -> Array[Dictionary]:
	## Executes affordable preset weapon purchases in order while docked and alive.
	var actions: Array[Dictionary] = []
	if ship == null or not ship.alive or not ship.docked:
		return actions

	var preset: Array[int] = SLOOP_PRESET if ship.hull_id == GameConstants.HULL_SLOOP else BRIG_PRESET
	for slot_idx in range(mini(preset.size(), GameConstants.MAX_WEAPON_SLOTS)):
		if ship.weapons[slot_idx] != GameConstants.WEAPON_NONE:
			continue
		var weapon_id: int = preset[slot_idx]
		var spec: Dictionary = GameConstants.get_weapon(weapon_id)
		var cost: int = int(spec.get("cost", 0))
		if ship.get_gold_int() < cost:
			break
		var bought: bool = EconomyLedger.apply_shop_action(ship, GameConstants.SHOP_BUY, -1, weapon_id)
		if not bought:
			break
		actions.append({
			"action_type": GameConstants.SHOP_BUY,
			"slot_idx": slot_idx,
			"item_id": weapon_id,
			"cost": cost,
		})

	return actions


func _compute_lane_steer(
	ship: ShipState,
	lane: int,
	world: WorldState,
	spatial: SpatialGrid2D
) -> Vector2:
	# 1. If currently inside an untanked enemy tower/stronghold, back out immediately.
	var threatening_struct: WorldState.StructureState = _find_untanked_enemy_structure_threatening(
		ship.pos,
		0.0,
		ship.team,
		world
	)
	if threatening_struct != null:
		var away: Vector2 = (ship.pos - threatening_struct.pos)
		var away_dir: Vector2 = away.normalized() if away.length_squared() > 1e-4 else (_get_allied_harbor_pos(ship.team) - ship.pos).normalized()
		var back_goal: Vector2 = ship.pos + away_dir * 12.0
		return _avoid_obstacles(ship, away_dir, back_goal, world, spatial)

	# 2. Follow lane waypoints toward enemy Stronghold.
	var waypoints: PackedVector2Array = ArenaLayout.get_lane_waypoints(ship.team, lane)
	if waypoints.is_empty():
		return Vector2.ZERO

	var seg_idx: int = _closest_lane_segment(ship.pos, waypoints)
	var target_wp_idx: int = mini(seg_idx + 1, waypoints.size() - 1)
	while target_wp_idx < waypoints.size() - 1 and ship.pos.distance_to(waypoints[target_wp_idx]) <= WAYPOINT_ADVANCE_DIST_M:
		target_wp_idx += 1

	var goal_pos: Vector2 = waypoints[target_wp_idx]

	# Stand off at 16.5 m when pushing the enemy Stronghold so weapons fire without colliding.
	if target_wp_idx == waypoints.size() - 1:
		var prev_wp: Vector2 = waypoints[maxi(0, target_wp_idx - 1)]
		var approach_dir: Vector2 = (prev_wp - goal_pos).normalized()
		if approach_dir.length_squared() > 1e-4:
			goal_pos = goal_pos + approach_dir * 16.5

	# 3. If an enemy structure ahead is untanked by allied creeps, wait outside its range.
	var block_struct: WorldState.StructureState = _find_untanked_enemy_structure_ahead(
		ship,
		goal_pos,
		world
	)
	if block_struct != null:
		var danger_r: float = _structure_danger_radius(block_struct)
		var hold_dir: Vector2 = (ship.pos - block_struct.pos).normalized()
		if hold_dir.length_squared() <= 1e-4:
			hold_dir = (_get_allied_harbor_pos(ship.team) - block_struct.pos).normalized()
		var hold_pos: Vector2 = block_struct.pos + hold_dir * (danger_r + 3.5)
		if ship.pos.distance_to(hold_pos) <= 3.0:
			return Vector2.ZERO
		var to_hold: Vector2 = (hold_pos - ship.pos).normalized()
		return _avoid_obstacles(ship, to_hold, hold_pos, world, spatial)

	# 4. If an enemy creep is within 19 m and safe from tower fire, pace/orbit at ~15 m to clear wave.
	var nearby_enemy_creep: WorldState.CreepState = _find_nearest_enemy_creep(ship, world, 19.0)
	if nearby_enemy_creep != null and _find_untanked_enemy_structure_threatening(nearby_enemy_creep.pos, 0.0, ship.team, world) == null:
		var to_creep: Vector2 = nearby_enemy_creep.pos - ship.pos
		var d_creep: float = to_creep.length()
		if d_creep <= 17.5:
			var c_dir: Vector2 = to_creep / maxf(d_creep, 1e-4)
			var orbit_sign: float = float(_orbit_signs.get(ship.id, 1.0))
			var perp: Vector2 = Vector2(-c_dir.y, c_dir.x) * orbit_sign
			var desired_c: Vector2 = perp if d_creep >= 13.0 else (-c_dir * 0.6 + perp * 0.8).normalized()
			desired_c = _apply_tower_safety_bias(ship, desired_c, world)
			return _avoid_obstacles(ship, desired_c, ship.pos + desired_c * 10.0, world, spatial)

	# 5. If pushing a tanked enemy tower, hold ~16.5 m from it instead of sailing past/into it.
	var tanked_tower: WorldState.StructureState = _find_nearest_enemy_structure(ship.pos, world, 24.0, ship.team)
	if tanked_tower != null and _has_allied_creep_near(tanked_tower.pos, CREEP_TANK_RADIUS_M, ship.team, world):
		var d_st: float = ship.pos.distance_to(tanked_tower.pos)
		if d_st <= 17.5:
			var from_st: Vector2 = (ship.pos - tanked_tower.pos).normalized()
			var orbit_sign: float = float(_orbit_signs.get(ship.id, 1.0))
			var perp_st: Vector2 = Vector2(-from_st.y, from_st.x) * orbit_sign
			var desired_st: Vector2 = (from_st * 0.4 + perp_st * 0.9).normalized() if d_st < 15.0 else perp_st
			return _avoid_obstacles(ship, desired_st, ship.pos + desired_st * 10.0, world, spatial)

	var to_goal: Vector2 = goal_pos - ship.pos
	if to_goal.length() <= 2.5:
		return Vector2.ZERO

	var desired_dir: Vector2 = to_goal.normalized()
	desired_dir = _apply_allied_separation(ship, desired_dir, world)
	desired_dir = _apply_tower_safety_bias(ship, desired_dir, world)
	return _avoid_obstacles(ship, desired_dir, goal_pos, world, spatial)


func _avoid_obstacles(
	ship: ShipState,
	desired_dir: Vector2,
	goal_pos: Vector2,
	world: WorldState,
	spatial: SpatialGrid2D
) -> Vector2:
	if desired_dir.length_squared() <= 1e-6:
		return Vector2.ZERO

	var base_dir: Vector2 = desired_dir.normalized()
	if not _is_direction_blocked(ship.pos, base_dir, ship.radius, world, spatial):
		_avoid_signs.erase(ship.id)
		return base_dir

	var prev_sign: float = float(_avoid_signs.get(ship.id, 0.0))
	var forward_heading: Vector2 = Vector2.from_angle(ship.heading)
	var probe_angles_deg: Array[float] = [30.0, 60.0, 90.0, 120.0, 150.0]

	for angle_deg in probe_angles_deg:
		var rad: float = deg_to_rad(angle_deg)
		var left_dir: Vector2 = base_dir.rotated(rad)
		var right_dir: Vector2 = base_dir.rotated(-rad)
		var left_ok: bool = not _is_direction_blocked(ship.pos, left_dir, ship.radius, world, spatial)
		var right_ok: bool = not _is_direction_blocked(ship.pos, right_dir, ship.radius, world, spatial)

		if left_ok and not right_ok:
			_avoid_signs[ship.id] = 1.0
			return left_dir
		if right_ok and not left_ok:
			_avoid_signs[ship.id] = -1.0
			return right_dir
		if left_ok and right_ok:
			var left_score: float = _score_avoid_candidate(ship.pos, left_dir, goal_pos, forward_heading, prev_sign, 1.0)
			var right_score: float = _score_avoid_candidate(ship.pos, right_dir, goal_pos, forward_heading, prev_sign, -1.0)
			if left_score >= right_score:
				_avoid_signs[ship.id] = 1.0
				return left_dir
			_avoid_signs[ship.id] = -1.0
			return right_dir

	return -base_dir


func _score_avoid_candidate(
	pos: Vector2,
	cand_dir: Vector2,
	goal_pos: Vector2,
	forward_heading: Vector2,
	prev_sign: float,
	sign_val: float
) -> float:
	var probe_pt: Vector2 = pos + cand_dir * PROBE_LOOKAHEAD_M
	var goal_dist: float = probe_pt.distance_to(goal_pos)
	var score: float = -goal_dist
	score += cand_dir.dot(forward_heading) * 2.5
	if prev_sign != 0.0 and signf(prev_sign) == signf(sign_val):
		score += 4.0
	return score


func _is_direction_blocked(
	pos: Vector2,
	dir: Vector2,
	ship_radius: float,
	world: WorldState,
	spatial: SpatialGrid2D
) -> bool:
	var end_pos: Vector2 = pos + dir * PROBE_LOOKAHEAD_M

	# 1. Arena perimeter margin checks (only block directions moving into the boundary).
	var margin: float = ship_radius + 3.0
	if end_pos.x < margin and dir.x < 0.0:
		return true
	if end_pos.x > GameConstants.ARENA_WIDTH - margin and dir.x > 0.0:
		return true
	if end_pos.y < margin and dir.y < 0.0:
		return true
	if end_pos.y > GameConstants.ARENA_HEIGHT - margin and dir.y > 0.0:
		return true

	# 2. Raw centerline LOS check via SpatialGrid2D if available.
	if spatial != null and spatial.segment_blocked_by_island(pos, end_pos):
		return true

	# 3. Inflated island clearance check within ship.radius + 6.0 m look-ahead envelope.
	var clearance: float = ship_radius + 2.0
	var proximity_check_r: float = ship_radius + OBSTACLE_CLEARANCE_PAD_M
	for isl in _islands_cache:
		var isl_pos: Vector2 = isl.get("pos", Vector2.ZERO)
		var isl_rad: float = float(isl.get("radius", 1.0))
		var half_len: float = float(isl.get("half_len", 0.0))
		var kind: String = String(isl.get("kind", "circle"))
		var angle: float = float(isl.get("angle", 0.0))

		var max_reach: float = isl_rad + half_len + PROBE_LOOKAHEAD_M + proximity_check_r
		if pos.distance_squared_to(isl_pos) > max_reach * max_reach:
			continue

		var closest_info: Dictionary = _closest_point_on_island(pos, isl)
		var surf_pt: Vector2 = closest_info["closest"]
		var outward: Vector2 = pos - surf_pt
		var dist_to_spine: float = outward.length()
		if dist_to_spine <= isl_rad + clearance:
			var outward_n: Vector2 = outward / maxf(dist_to_spine, 1e-4)
			if dir.dot(outward_n) <= 0.15:
				return true
			continue

		if kind == "capsule":
			if _segment_hits_capsule(pos, end_pos, isl_pos, half_len, isl_rad + clearance, angle):
				return true
		else:
			if _segment_hits_circle(pos, end_pos, isl_pos, isl_rad + clearance):
				return true

	# 4. Active structures (Strongholds and Defense Towers) clearance check.
	if world != null:
		for st in world.structures:
			if not st.alive or st.hp <= 0.0:
				continue
			var st_reach: float = st.radius + PROBE_LOOKAHEAD_M + proximity_check_r
			if pos.distance_squared_to(st.pos) > st_reach * st_reach:
				continue

			var outward: Vector2 = pos - st.pos
			var d_st: float = outward.length()
			if d_st <= st.radius + clearance:
				var outward_n: Vector2 = outward / maxf(d_st, 1e-4)
				if dir.dot(outward_n) <= 0.15:
					return true
				continue

			if _segment_hits_circle(pos, end_pos, st.pos, st.radius + clearance):
				return true

	return false


func _closest_point_on_island(point: Vector2, isl: Dictionary) -> Dictionary:
	var isl_pos: Vector2 = isl.get("pos", Vector2.ZERO)
	var kind: String = String(isl.get("kind", "circle"))
	if kind == "capsule":
		var half_len: float = float(isl.get("half_len", 0.0))
		var angle: float = float(isl.get("angle", 0.0))
		var axis: Vector2 = Vector2.from_angle(angle)
		var proj: float = clampf((point - isl_pos).dot(axis), -half_len, half_len)
		return {"closest": isl_pos + axis * proj}
	return {"closest": isl_pos}


func _segment_hits_circle(a: Vector2, b: Vector2, center: Vector2, radius: float) -> bool:
	var f: Vector2 = a - center
	var r_sq: float = radius * radius
	if f.length_squared() <= r_sq:
		return true
	var d: Vector2 = b - a
	var len_sq: float = d.length_squared()
	if len_sq <= 1e-10:
		return false
	var t: float = clampf(-f.dot(d) / len_sq, 0.0, 1.0)
	var closest: Vector2 = a + d * t
	return closest.distance_squared_to(center) <= r_sq


func _segment_hits_capsule(
	from_pos: Vector2,
	to_pos: Vector2,
	cap_pos: Vector2,
	half_len: float,
	radius: float,
	angle: float
) -> bool:
	var a: Vector2 = (from_pos - cap_pos).rotated(-angle)
	var b: Vector2 = (to_pos - cap_pos).rotated(-angle)

	var cx_a: float = clampf(a.x, -half_len, half_len)
	if (a - Vector2(cx_a, 0.0)).length_squared() <= radius * radius:
		return true

	if _segment_hits_circle(a, b, Vector2(-half_len, 0.0), radius):
		return true
	if _segment_hits_circle(a, b, Vector2(half_len, 0.0), radius):
		return true

	var dy: float = b.y - a.y
	if absf(dy) > 1e-8:
		var dx: float = b.x - a.x
		for y_edge in [-radius, radius]:
			var t_edge: float = (y_edge - a.y) / dy
			if t_edge >= 0.0 and t_edge <= 1.0:
				var hit_x: float = a.x + dx * t_edge
				if hit_x >= -half_len and hit_x <= half_len:
					return true

	return false


func _apply_tower_safety_bias(ship: ShipState, desired_dir: Vector2, world: WorldState) -> Vector2:
	if world == null or desired_dir.length_squared() <= 1e-6:
		return desired_dir
	var probe: Vector2 = ship.pos + desired_dir * 6.0
	var danger_st: WorldState.StructureState = _find_untanked_enemy_structure_threatening(probe, 1.5, ship.team, world)
	if danger_st == null:
		return desired_dir
	var away: Vector2 = (ship.pos - danger_st.pos).normalized()
	if away.length_squared() <= 1e-4:
		return desired_dir
	if desired_dir.dot(away) < 0.0:
		var tangent: Vector2 = desired_dir - away * desired_dir.dot(away)
		if tangent.length_squared() > 1e-4:
			return (tangent.normalized() * 0.7 + away * 0.7).normalized()
		return away
	return desired_dir


func _apply_allied_separation(ship: ShipState, desired_dir: Vector2, world: WorldState) -> Vector2:
	if world == null:
		return desired_dir
	var sep := Vector2.ZERO
	for other in world.ships:
		if other.id == ship.id or not other.alive or other.team != ship.team:
			continue
		var min_sep: float = ship.radius + other.radius + 2.5
		var diff: Vector2 = ship.pos - other.pos
		var d_sq: float = diff.length_squared()
		if d_sq > 1e-4 and d_sq < min_sep * min_sep:
			var d: float = sqrt(d_sq)
			sep += (diff / d) * ((min_sep - d) / min_sep)
	if sep.length_squared() > 1e-6:
		return (desired_dir + sep * 0.6).normalized()
	return desired_dir


func _find_nearest_enemy_hero(ship: ShipState, world: WorldState, max_range: float) -> ShipState:
	var best: ShipState = null
	var best_d_sq: float = max_range * max_range
	for other in world.ships:
		if not other.alive or other.team == ship.team:
			continue
		var d_sq: float = ship.pos.distance_squared_to(other.pos)
		if d_sq <= best_d_sq:
			best_d_sq = d_sq
			best = other
	return best


func _find_nearest_enemy_creep(ship: ShipState, world: WorldState, max_range: float) -> WorldState.CreepState:
	var best: WorldState.CreepState = null
	var best_d_sq: float = max_range * max_range
	for creep in world.creeps:
		if not creep.alive or creep.hp <= 0.0 or creep.team == ship.team:
			continue
		var d_sq: float = ship.pos.distance_squared_to(creep.pos)
		if d_sq <= best_d_sq:
			best_d_sq = d_sq
			best = creep
	return best


func _find_nearest_enemy_structure(
	pos: Vector2,
	world: WorldState,
	max_range: float,
	allied_team: int
) -> WorldState.StructureState:
	var best: WorldState.StructureState = null
	var best_d_sq: float = max_range * max_range
	for st in world.structures:
		if not st.alive or st.hp <= 0.0 or st.team == allied_team:
			continue
		var d_sq: float = pos.distance_squared_to(st.pos)
		if d_sq <= best_d_sq:
			best_d_sq = d_sq
			best = st
	return best


func _compute_nearest_enemy_aim(ship: ShipState, world: WorldState, max_range: float) -> Vector2:
	if world == null:
		return Vector2.ZERO
	var best_pos: Vector2 = Vector2.ZERO
	var best_d_sq: float = max_range * max_range
	var found: bool = false

	for other in world.ships:
		if not other.alive or other.team == ship.team:
			continue
		var d_sq: float = ship.pos.distance_squared_to(other.pos)
		if d_sq <= best_d_sq:
			best_d_sq = d_sq
			best_pos = other.pos
			found = true

	if not found:
		for creep in world.creeps:
			if not creep.alive or creep.hp <= 0.0 or creep.team == ship.team:
				continue
			var d_sq: float = ship.pos.distance_squared_to(creep.pos)
			if d_sq <= best_d_sq:
				best_d_sq = d_sq
				best_pos = creep.pos
				found = true

	if not found:
		for st in world.structures:
			if not st.alive or st.hp <= 0.0 or st.team == ship.team:
				continue
			var d_sq: float = ship.pos.distance_squared_to(st.pos)
			if d_sq <= best_d_sq:
				best_d_sq = d_sq
				best_pos = st.pos
				found = true

	if not found:
		return Vector2.ZERO
	return (best_pos - ship.pos).limit_length(10.0) / 10.0


func _nearest_enemy_hero_or_struct_distance(ship: ShipState, world: WorldState) -> float:
	var best_d: float = INF
	for other in world.ships:
		if not other.alive or other.team == ship.team:
			continue
		best_d = minf(best_d, ship.pos.distance_to(other.pos))
	for st in world.structures:
		if not st.alive or st.hp <= 0.0 or st.team == ship.team:
			continue
		best_d = minf(best_d, ship.pos.distance_to(st.pos))
	return best_d


func _structure_danger_radius(st: WorldState.StructureState) -> float:
	if st.kind == GameConstants.STRUCT_STRONGHOLD:
		return GameConstants.STRONGHOLD_RANGE
	return GameConstants.TOWER_RANGE


func _has_allied_creep_near(
	struct_pos: Vector2,
	radius: float,
	allied_team: int,
	world: WorldState
) -> bool:
	var r_sq: float = radius * radius
	for creep in world.creeps:
		if not creep.alive or creep.hp <= 0.0 or creep.team != allied_team:
			continue
		if creep.pos.distance_squared_to(struct_pos) <= r_sq:
			return true
	return false


func _find_untanked_enemy_structure_threatening(
	pos: Vector2,
	extra_pad: float,
	allied_team: int,
	world: WorldState
) -> WorldState.StructureState:
	for st in world.structures:
		if not st.alive or st.hp <= 0.0 or st.team == allied_team:
			continue
		var danger_r: float = _structure_danger_radius(st) + extra_pad
		if pos.distance_to(st.pos) <= danger_r:
			if not _has_allied_creep_near(st.pos, CREEP_TANK_RADIUS_M, allied_team, world):
				return st
	return null


func _find_untanked_enemy_structure_ahead(
	ship: ShipState,
	goal_pos: Vector2,
	world: WorldState
) -> WorldState.StructureState:
	for st in world.structures:
		if not st.alive or st.hp <= 0.0 or st.team == ship.team:
			continue
		var danger_r: float = _structure_danger_radius(st) + 2.0
		if _has_allied_creep_near(st.pos, CREEP_TANK_RADIUS_M, ship.team, world):
			continue
		if _segment_hits_circle(ship.pos, goal_pos, st.pos, danger_r):
			return st
	return null


func _is_enemy_hero_safe_to_engage(
	ship: ShipState,
	enemy: ShipState,
	world: WorldState
) -> bool:
	# Allow skirmishing only if neither the bot nor the enemy is deep inside an untanked tower.
	if _find_untanked_enemy_structure_threatening(ship.pos, 0.0, ship.team, world) != null:
		return false
	if _find_untanked_enemy_structure_threatening(enemy.pos, -4.0, ship.team, world) != null:
		return false
	return true


func _get_allied_harbor_pos(team: int) -> Vector2:
	var harbor: Dictionary = _harbors_cache.get(team, {})
	if harbor.is_empty():
		return ArenaLayout.CORAL_HARBOR_POS if team == GameConstants.TEAM_CORAL else ArenaLayout.VIOLET_HARBOR_POS
	return harbor["pos"]


func _closest_lane_segment(pos: Vector2, waypoints: PackedVector2Array) -> int:
	if waypoints.size() <= 1:
		return 0
	var best_seg: int = 0
	var best_dist_sq: float = INF
	for i in range(waypoints.size() - 1):
		var a: Vector2 = waypoints[i]
		var b: Vector2 = waypoints[i + 1]
		var ab: Vector2 = b - a
		var ab_len_sq: float = ab.length_squared()
		var proj: Vector2 = a
		if ab_len_sq > 1e-8:
			var t: float = clampf((pos - a).dot(ab) / ab_len_sq, 0.0, 1.0)
			proj = a + ab * t
		var d_sq: float = pos.distance_squared_to(proj)
		if d_sq < best_dist_sq:
			best_dist_sq = d_sq
			best_seg = i
	return best_seg
