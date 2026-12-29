@tool
class_name CreepAI
extends RefCounted
## Pure simulation AI for lane gunboat creep waves and defensive structures (Towers & Strongholds).

const WAYPOINT_REACH_RADIUS: float = 3.5
const LEASH_RETURN_TOLERANCE: float = 3.5
const AVOID_LOOKAHEAD_M: float = 6.0


static func step_waves_and_creeps(world: WorldState, spatial: SpatialGrid2D, dt: float) -> void:
	## Spawns periodic 25 s gunboat waves and steps creep navigation, leash, combat, and separation.
	if world == null or spatial == null or dt <= 0.0:
		return

	while world.match_time >= world.next_wave_time:
		_spawn_wave(world)
		world.next_wave_time += GameConstants.CREEP_WAVE_INTERVAL_SEC

	var alive_creeps: Array[WorldState.CreepState] = []
	for creep in world.creeps:
		if not creep.alive or creep.hp <= 0.0:
			creep.alive = false
			creep.hp = 0.0
			continue

		alive_creeps.append(creep)

		if creep.slow_t > 0.0:
			creep.slow_t = maxf(0.0, creep.slow_t - dt)
			if creep.slow_t <= 0.0:
				creep.slow_pct = 0.0

		creep.weapon_cd = maxf(0.0, creep.weapon_cd - dt)

		var waypoints: PackedVector2Array = ArenaLayout.get_lane_waypoints(creep.team, creep.lane)
		if creep.lane_anchor == Vector2.ZERO and not waypoints.is_empty():
			creep.lane_anchor = _closest_point_on_polyline(creep.pos, waypoints)

		var move_speed: float = GameConstants.CREEP_SPEED * creep.get_speed_multiplier()

		if creep.target_kind == -1:
			_steer_creep_toward(creep, creep.lane_anchor, move_speed, spatial, dt)
			if creep.pos.distance_to(creep.lane_anchor) <= LEASH_RETURN_TOLERANCE:
				creep.target_kind = GameConstants.TARGET_KIND_NONE
				creep.target_id = 0
				creep.lane_anchor = _closest_point_on_polyline(creep.pos, waypoints)
			continue

		if creep.pos.distance_to(creep.lane_anchor) > GameConstants.CREEP_LEASH_RADIUS:
			creep.target_id = 0
			creep.target_kind = -1
			_steer_creep_toward(creep, creep.lane_anchor, move_speed, spatial, dt)
			continue

		var target_info: Dictionary = _find_creep_target(creep, world, spatial)
		if not target_info.is_empty():
			creep.target_id = int(target_info["id"])
			creep.target_kind = int(target_info["kind"])
			var target_pos: Vector2 = target_info["pos"]
			var target_vel: Vector2 = target_info["vel"]
			var dist_to_target: float = creep.pos.distance_to(target_pos)

			if dist_to_target <= GameConstants.CREEP_RANGE:
				creep.vel = Vector2.ZERO
				creep.heading = (target_pos - creep.pos).angle()
				if creep.weapon_cd <= 0.0:
					_fire_npc_projectile(
						world,
						spatial,
						creep.team,
						GameConstants.ATTACKER_CREEP,
						GameConstants.PROJ_CREEP,
						creep.pos,
						creep.target_id,
						creep.target_kind,
						target_pos,
						target_vel,
						GameConstants.CREEP_RANGE,
						GameConstants.CREEP_DAMAGE,
						GameConstants.CREEP_PROJ_SPEED
					)
					creep.weapon_cd = GameConstants.CREEP_CD
			else:
				_steer_creep_toward(creep, target_pos, move_speed, spatial, dt)
		else:
			creep.target_id = 0
			creep.target_kind = GameConstants.TARGET_KIND_NONE
			if not waypoints.is_empty():
				creep.lane_anchor = _closest_point_on_polyline(creep.pos, waypoints)
				var max_wp: int = waypoints.size() - 1
				creep.waypoint_idx = clampi(creep.waypoint_idx, 0, max_wp)
				while creep.waypoint_idx < max_wp and creep.pos.distance_to(waypoints[creep.waypoint_idx]) <= WAYPOINT_REACH_RADIUS:
					creep.waypoint_idx += 1
				_steer_creep_toward(creep, waypoints[creep.waypoint_idx], move_speed, spatial, dt)

	var creep_count: int = alive_creeps.size()
	if creep_count > 1:
		for _pass_idx in range(2):
			for i in range(creep_count):
				var creep_a: WorldState.CreepState = alive_creeps[i]
				for j in range(i + 1, creep_count):
					var creep_b: WorldState.CreepState = alive_creeps[j]
					var pair_res: Dictionary = spatial.resolve_ship_pair(
						creep_a.pos,
						creep_a.radius,
						creep_b.pos,
						creep_b.radius
					)
					creep_a.pos = pair_res["a_pos"]
					creep_b.pos = pair_res["b_pos"]

		for creep in alive_creeps:
			var env_res: Dictionary = spatial.resolve_ship_environment(creep.pos, creep.vel, creep.radius, false)
			creep.pos = env_res["pos"]
			creep.vel = env_res["vel"]

	var kept_creeps: Array[WorldState.CreepState] = []
	for creep in world.creeps:
		if creep.alive and creep.hp > 0.0:
			kept_creeps.append(creep)
	world.creeps = kept_creeps


static func step_structures(world: WorldState, spatial: SpatialGrid2D, dt: float) -> void:
	## Updates structure colliders and fires Defense Towers & Strongholds (Creeps > Hero Ships).
	if world == null or spatial == null or dt <= 0.0:
		return

	for st in world.structures:
		if not st.alive or st.hp <= 0.0:
			st.alive = false
			st.hp = 0.0

	spatial.update_structures(world.structures)

	for st in world.structures:
		if not st.alive:
			continue

		st.weapon_cd = maxf(0.0, st.weapon_cd - dt)
		if st.weapon_cd > 0.0:
			continue

		var max_range: float = GameConstants.TOWER_RANGE
		var damage: float = GameConstants.TOWER_DAMAGE
		var cooldown: float = GameConstants.TOWER_CD
		var proj_speed: float = GameConstants.TOWER_PROJ_SPEED
		var proj_kind: int = GameConstants.PROJ_TOWER
		var attacker_kind: int = GameConstants.ATTACKER_TOWER

		if st.kind == GameConstants.STRUCT_STRONGHOLD:
			max_range = GameConstants.STRONGHOLD_RANGE
			damage = GameConstants.STRONGHOLD_DAMAGE
			cooldown = GameConstants.STRONGHOLD_CD
			proj_speed = GameConstants.STRONGHOLD_PROJ_SPEED
			proj_kind = GameConstants.PROJ_STRONGHOLD
			attacker_kind = GameConstants.ATTACKER_STRONGHOLD

		var target_info: Dictionary = _find_structure_target(st, max_range, world, spatial)
		if target_info.is_empty():
			continue

		_fire_npc_projectile(
			world,
			spatial,
			st.team,
			attacker_kind,
			proj_kind,
			st.pos,
			int(target_info["id"]),
			int(target_info["kind"]),
			target_info["pos"],
			target_info["vel"],
			max_range,
			damage,
			proj_speed
		)
		st.weapon_cd = cooldown


static func _spawn_wave(world: WorldState) -> void:
	for team_id in [GameConstants.TEAM_CORAL, GameConstants.TEAM_VIOLET]:
		for lane_id in [GameConstants.LANE_NORTH, GameConstants.LANE_SOUTH]:
			for boat_idx in range(GameConstants.CREEP_PER_LANE):
				var pose: Dictionary = ArenaLayout.get_creep_spawn_pose(team_id, lane_id, boat_idx)
				var creep := WorldState.CreepState.new()
				creep.id = world.alloc_id()
				creep.team = team_id
				creep.lane = lane_id
				creep.pos = pose["pos"]
				creep.heading = float(pose["heading"])
				creep.vel = Vector2.ZERO
				creep.radius = GameConstants.CREEP_RADIUS
				creep.max_hp = GameConstants.CREEP_MAX_HP
				creep.hp = GameConstants.CREEP_MAX_HP
				creep.alive = true
				creep.weapon_cd = 0.0
				creep.waypoint_idx = 1
				creep.lane_anchor = creep.pos
				world.creeps.append(creep)


static func _find_creep_target(
	creep: WorldState.CreepState,
	world: WorldState,
	spatial: SpatialGrid2D
) -> Dictionary:
	var best_unit: Dictionary = {}
	var best_unit_dist: float = GameConstants.CREEP_AGGRO_RADIUS + 1e-4

	for other in world.creeps:
		if not other.alive or other.hp <= 0.0 or other.team == creep.team:
			continue
		var d: float = creep.pos.distance_to(other.pos)
		if d <= best_unit_dist and not spatial.segment_blocked_by_island(creep.pos, other.pos):
			best_unit_dist = d
			best_unit = {
				"id": other.id,
				"kind": GameConstants.TARGET_KIND_CREEP,
				"pos": other.pos,
				"vel": other.vel,
			}

	for ship in world.ships:
		if not ship.alive or ship.hp <= 0.0 or ship.team == creep.team:
			continue
		var d: float = creep.pos.distance_to(ship.pos)
		if d <= best_unit_dist and not spatial.segment_blocked_by_island(creep.pos, ship.pos):
			best_unit_dist = d
			best_unit = {
				"id": ship.id,
				"kind": GameConstants.TARGET_KIND_SHIP,
				"pos": ship.pos,
				"vel": ship.vel,
			}

	if not best_unit.is_empty():
		return best_unit

	var best_struct: Dictionary = {}
	var best_struct_dist: float = GameConstants.CREEP_AGGRO_RADIUS + 1e-4
	for st in world.structures:
		if not st.alive or st.hp <= 0.0 or st.team == creep.team:
			continue
		var d: float = creep.pos.distance_to(st.pos)
		if d <= best_struct_dist and not spatial.segment_blocked_by_island(creep.pos, st.pos):
			best_struct_dist = d
			best_struct = {
				"id": st.id,
				"kind": GameConstants.TARGET_KIND_STRUCTURE,
				"pos": st.pos,
				"vel": Vector2.ZERO,
			}

	return best_struct


static func _find_structure_target(
	st: WorldState.StructureState,
	max_range: float,
	world: WorldState,
	spatial: SpatialGrid2D
) -> Dictionary:
	var best_creep: Dictionary = {}
	var best_creep_dist: float = max_range + 1e-4

	for creep in world.creeps:
		if not creep.alive or creep.hp <= 0.0 or creep.team == st.team:
			continue
		var d: float = st.pos.distance_to(creep.pos)
		if d <= best_creep_dist and not spatial.segment_blocked_by_island(st.pos, creep.pos):
			best_creep_dist = d
			best_creep = {
				"id": creep.id,
				"kind": GameConstants.TARGET_KIND_CREEP,
				"pos": creep.pos,
				"vel": creep.vel,
			}

	if not best_creep.is_empty():
		return best_creep

	var best_ship: Dictionary = {}
	var best_ship_dist: float = max_range + 1e-4
	for ship in world.ships:
		if not ship.alive or ship.hp <= 0.0 or ship.team == st.team:
			continue
		var d: float = st.pos.distance_to(ship.pos)
		if d <= best_ship_dist and not spatial.segment_blocked_by_island(st.pos, ship.pos):
			best_ship_dist = d
			best_ship = {
				"id": ship.id,
				"kind": GameConstants.TARGET_KIND_SHIP,
				"pos": ship.pos,
				"vel": ship.vel,
			}

	return best_ship


static func _fire_npc_projectile(
	world: WorldState,
	spatial: SpatialGrid2D,
	team: int,
	attacker_kind: int,
	proj_kind: int,
	origin: Vector2,
	target_id: int,
	target_kind: int,
	target_pos: Vector2,
	target_vel: Vector2,
	max_range: float,
	damage: float,
	proj_speed: float
) -> void:
	var dist: float = origin.distance_to(target_pos)
	var lead_t: float = clampf(dist / maxf(proj_speed, 1.0), 0.0, 0.5)
	var aim_pos: Vector2 = target_pos + target_vel * lead_t
	if spatial.segment_blocked_by_island(origin, aim_pos):
		aim_pos = target_pos

	var to_target: Vector2 = aim_pos - origin
	var dir: Vector2 = to_target.normalized() if to_target.length_squared() > 1e-8 else Vector2.RIGHT

	var proj := WorldState.ProjectileState.new()
	proj.id = world.alloc_id()
	proj.team = team
	proj.source_ship_id = 0
	proj.attacker_kind = attacker_kind
	proj.weapon_id = proj_kind
	proj.proj_kind = proj_kind
	proj.origin_pos = origin
	proj.pos = origin
	proj.prev_pos = origin
	proj.vel = dir * proj_speed
	proj.target_pos = aim_pos
	proj.target_id = target_id
	proj.target_kind = target_kind
	proj.flight_t = 0.0
	proj.duration_t = (max_range + 4.0) / maxf(proj_speed, 1.0)
	proj.damage = damage
	proj.radius = 0.35
	proj.aoe_radius = 0.0
	proj.slow_pct = 0.0
	proj.slow_duration = 0.0
	proj.blocked_by_islands = true
	proj.is_lobbed = false
	proj.alive = true
	world.projectiles.append(proj)

	world.projectile_events.append({
		"proj_id": proj.id,
		"team": proj.team,
		"proj_kind": proj.proj_kind,
		"origin": origin,
		"vel_or_target": proj.vel,
		"flight_t": proj.duration_t,
		"chain_target": Vector2.ZERO,
	})


static func _steer_creep_toward(
	creep: WorldState.CreepState,
	goal: Vector2,
	speed: float,
	spatial: SpatialGrid2D,
	dt: float
) -> void:
	var to_goal: Vector2 = goal - creep.pos
	if to_goal.length_squared() <= 1e-6:
		creep.vel = Vector2.ZERO
		return

	var desired_dir: Vector2 = to_goal.normalized()
	var steer_dir: Vector2 = _avoid_islands_dir(creep.pos, desired_dir, spatial)
	creep.heading = steer_dir.angle()
	creep.vel = steer_dir * speed
	creep.pos += creep.vel * dt

	# Creeps do not collide with Defense Towers or Strongholds (SPEC A2).
	var env_res: Dictionary = spatial.resolve_ship_environment(creep.pos, creep.vel, creep.radius, false)
	creep.pos = env_res["pos"]
	creep.vel = env_res["vel"]


static func _avoid_islands_dir(
	pos: Vector2,
	desired_dir: Vector2,
	spatial: SpatialGrid2D
) -> Vector2:
	if not spatial.segment_blocked_by_island(pos, pos + desired_dir * AVOID_LOOKAHEAD_M):
		return desired_dir

	for angle_deg in [30.0, -30.0, 60.0, -60.0, 90.0, -90.0]:
		var candidate: Vector2 = desired_dir.rotated(deg_to_rad(angle_deg))
		if not spatial.segment_blocked_by_island(pos, pos + candidate * AVOID_LOOKAHEAD_M):
			return candidate

	return desired_dir


static func _closest_point_on_polyline(point: Vector2, poly: PackedVector2Array) -> Vector2:
	if poly.is_empty():
		return point
	if poly.size() == 1:
		return poly[0]

	var best_pt: Vector2 = poly[0]
	var best_dist_sq: float = INF
	for i in range(poly.size() - 1):
		var a: Vector2 = poly[i]
		var b: Vector2 = poly[i + 1]
		var ab: Vector2 = b - a
		var ab_len_sq: float = ab.length_squared()
		var proj: Vector2 = a
		if ab_len_sq > 1e-8:
			var t: float = clampf((point - a).dot(ab) / ab_len_sq, 0.0, 1.0)
			proj = a + ab * t
		var d_sq: float = point.distance_squared_to(proj)
		if d_sq < best_dist_sq:
			best_dist_sq = d_sq
			best_pt = proj

	return best_pt
