@tool
class_name AutoFireSystem
extends RefCounted
## Pure simulation system for 360-degree ship auto-fire targeting and ballistic/AoE projectile resolution.


static func step_ship_weapons(
	ship: ShipState,
	world: WorldState,
	spatial: SpatialGrid2D,
	dt: float
) -> void:
	## Ticks weapon slot cooldowns and fires all ready slots using Ships > Creeps > Towers > Stronghold priority.
	if ship == null or world == null or dt <= 0.0:
		return

	for i in range(GameConstants.MAX_WEAPON_SLOTS):
		ship.weapon_cds[i] = maxf(0.0, ship.weapon_cds[i] - dt)

	if not ship.alive:
		return

	for i in range(GameConstants.MAX_WEAPON_SLOTS):
		var weapon_id: int = ship.weapons[i]
		if weapon_id == GameConstants.WEAPON_NONE or ship.weapon_cds[i] > 0.0:
			continue

		var spec: Dictionary = GameConstants.get_weapon(weapon_id)
		var weapon_range: float = float(spec.get("range", 0.0))
		var blocked_by_islands: bool = bool(spec.get("blocked_by_islands", true))
		var target: Dictionary = _select_ship_target(ship, world, spatial, weapon_range, blocked_by_islands)
		if target.is_empty():
			continue

		ship.weapon_cds[i] = float(spec.get("cooldown", 1.0))
		_fire_weapon_slot(ship, weapon_id, spec, target, world, spatial)

	_evaluate_stronghold_outcome(world)


static func step_projectiles(
	world: WorldState,
	spatial: SpatialGrid2D,
	dt: float
) -> void:
	## Advances all active projectiles (Mortar lobs and swept flat ballistics) and prunes finished shots.
	if world == null or dt <= 0.0:
		return

	var structures_dirty: bool = false

	for proj in world.projectiles:
		if not proj.alive:
			continue

		if proj.is_lobbed:
			if proj.flight_t <= 0.0 and proj.origin_pos == Vector2.ZERO and proj.pos != Vector2.ZERO:
				proj.origin_pos = proj.pos
			proj.prev_pos = proj.pos
			proj.flight_t += dt
			var t_norm: float = clampf(proj.flight_t / maxf(proj.duration_t, 0.0001), 0.0, 1.0)
			proj.pos = proj.origin_pos.lerp(proj.target_pos, t_norm)
			if proj.flight_t >= proj.duration_t:
				proj.pos = proj.target_pos
				if _detonate_mortar(proj, world):
					structures_dirty = true
				proj.alive = false
			continue

		proj.prev_pos = proj.pos
		proj.pos += proj.vel * dt
		proj.flight_t += dt

		var t_island: float = 2.0
		if proj.blocked_by_islands and spatial != null:
			t_island = spatial.segment_hits_island_t(proj.prev_pos, proj.pos)

		var hit: Dictionary = _find_earliest_enemy_hit(proj, world, spatial)
		var t_enemy: float = float(hit.get("t", 2.0))

		if t_island <= 1.0 and t_island < t_enemy:
			proj.alive = false
			continue

		if t_enemy <= 1.0:
			var hit_kind: int = int(hit["kind"])
			var hit_obj: RefCounted = hit["obj"]
			var killed_struct: bool = _apply_projectile_hit(proj, hit_kind, hit_obj, world)
			if killed_struct:
				structures_dirty = true
			proj.alive = false
			continue

		if (
			proj.flight_t >= proj.duration_t
			or proj.pos.x < 0.0
			or proj.pos.x > GameConstants.ARENA_WIDTH
			or proj.pos.y < 0.0
			or proj.pos.y > GameConstants.ARENA_HEIGHT
		):
			proj.alive = false

	if structures_dirty and spatial != null:
		spatial.update_structures(world.structures)

	var kept: Array[WorldState.ProjectileState] = []
	for proj in world.projectiles:
		if proj.alive:
			kept.append(proj)
	world.projectiles = kept

	_evaluate_stronghold_outcome(world)


static func _select_ship_target(
	ship: ShipState,
	world: WorldState,
	spatial: SpatialGrid2D,
	weapon_range: float,
	blocked_by_islands: bool
) -> Dictionary:
	var range_sq: float = weapon_range * weapon_range

	# Tier 1: Enemy Hero Ships
	var best_ship: ShipState = null
	var best_dist_sq: float = INF
	for s in world.ships:
		if not s.alive or s.team == ship.team:
			continue
		var d_sq: float = ship.pos.distance_squared_to(s.pos)
		if d_sq <= range_sq and d_sq < best_dist_sq:
			if blocked_by_islands and spatial != null and spatial.segment_blocked_by_island(ship.pos, s.pos):
				continue
			best_dist_sq = d_sq
			best_ship = s
	if best_ship != null:
		return {
			"kind": GameConstants.TARGET_KIND_SHIP,
			"id": best_ship.id,
			"obj": best_ship,
			"pos": best_ship.pos,
			"vel": best_ship.vel,
		}

	# Tier 2: Enemy Lane Creeps
	var best_creep: WorldState.CreepState = null
	best_dist_sq = INF
	for c in world.creeps:
		if not c.alive or c.team == ship.team:
			continue
		var d_sq: float = ship.pos.distance_squared_to(c.pos)
		if d_sq <= range_sq and d_sq < best_dist_sq:
			if blocked_by_islands and spatial != null and spatial.segment_blocked_by_island(ship.pos, c.pos):
				continue
			best_dist_sq = d_sq
			best_creep = c
	if best_creep != null:
		return {
			"kind": GameConstants.TARGET_KIND_CREEP,
			"id": best_creep.id,
			"obj": best_creep,
			"pos": best_creep.pos,
			"vel": best_creep.vel,
		}

	# Tier 3: Enemy Defense Towers
	var best_tower: WorldState.StructureState = null
	best_dist_sq = INF
	for st in world.structures:
		if not st.alive or st.team == ship.team or st.kind != GameConstants.STRUCT_TOWER:
			continue
		var d_sq: float = ship.pos.distance_squared_to(st.pos)
		if d_sq <= range_sq and d_sq < best_dist_sq:
			if blocked_by_islands and spatial != null and spatial.segment_blocked_by_island(ship.pos, st.pos):
				continue
			best_dist_sq = d_sq
			best_tower = st
	if best_tower != null:
		return {
			"kind": GameConstants.TARGET_KIND_STRUCTURE,
			"id": best_tower.id,
			"obj": best_tower,
			"pos": best_tower.pos,
			"vel": Vector2.ZERO,
		}

	# Tier 4: Enemy Stronghold
	var best_stronghold: WorldState.StructureState = null
	best_dist_sq = INF
	for st in world.structures:
		if not st.alive or st.team == ship.team or st.kind != GameConstants.STRUCT_STRONGHOLD:
			continue
		var d_sq: float = ship.pos.distance_squared_to(st.pos)
		if d_sq <= range_sq and d_sq < best_dist_sq:
			if blocked_by_islands and spatial != null and spatial.segment_blocked_by_island(ship.pos, st.pos):
				continue
			best_dist_sq = d_sq
			best_stronghold = st
	if best_stronghold != null:
		return {
			"kind": GameConstants.TARGET_KIND_STRUCTURE,
			"id": best_stronghold.id,
			"obj": best_stronghold,
			"pos": best_stronghold.pos,
			"vel": Vector2.ZERO,
		}

	return {}


static func _fire_weapon_slot(
	ship: ShipState,
	weapon_id: int,
	spec: Dictionary,
	target: Dictionary,
	world: WorldState,
	spatial: SpatialGrid2D
) -> void:
	var target_pos: Vector2 = target["pos"]
	var target_vel: Vector2 = target["vel"]
	var target_kind: int = int(target["kind"])
	var target_id: int = int(target["id"])
	var target_obj: RefCounted = target["obj"]

	if weapon_id == GameConstants.WEAPON_COIL:
		var primary_dmg: float = float(spec.get("damage", 75.0))
		var struct_killed: bool = _apply_direct_damage(
			target_kind,
			target_obj,
			primary_dmg,
			ship.id,
			GameConstants.ATTACKER_HERO,
			0.0,
			0.0,
			0,
			world
		)

		var chain_range: float = float(spec.get("chain_range", 9.0))
		var chain_target: Dictionary = _find_closest_chain_target(
			ship.team,
			target_pos,
			target_kind,
			target_id,
			chain_range,
			world
		)
		var chain_pos := Vector2(-1.0, -1.0)
		if not chain_target.is_empty():
			chain_pos = chain_target["pos"]
			var chain_dmg: float = float(spec.get("chain_damage", 45.0))
			if _apply_direct_damage(
				int(chain_target["kind"]),
				chain_target["obj"],
				chain_dmg,
				ship.id,
				GameConstants.ATTACKER_HERO,
				0.0,
				0.0,
				GameConstants.STATUS_CHAIN,
				world
			):
				struct_killed = true

		if struct_killed and spatial != null:
			spatial.update_structures(world.structures)

		world.projectile_events.append({
			"proj_id": world.alloc_id(),
			"team": ship.team,
			"proj_kind": GameConstants.WEAPON_COIL,
			"origin": ship.pos,
			"vel_or_target": target_pos,
			"flight_t": 0.0,
			"chain_target": chain_pos,
		})
		return

	if weapon_id == GameConstants.WEAPON_MORTAR:
		var weapon_range: float = float(spec.get("range", 38.0))
		var flight_time: float = float(spec.get("flight_time", 1.40))
		var pred_pos: Vector2 = target_pos + target_vel * 0.45
		var land_pos: Vector2 = ship.pos + (pred_pos - ship.pos).limit_length(weapon_range)
		land_pos.x = clampf(land_pos.x, 0.0, GameConstants.ARENA_WIDTH)
		land_pos.y = clampf(land_pos.y, 0.0, GameConstants.ARENA_HEIGHT)

		var mortar_proj := WorldState.ProjectileState.new()
		mortar_proj.id = world.alloc_id()
		mortar_proj.team = ship.team
		mortar_proj.source_ship_id = ship.id
		mortar_proj.attacker_kind = GameConstants.ATTACKER_HERO
		mortar_proj.weapon_id = GameConstants.WEAPON_MORTAR
		mortar_proj.proj_kind = GameConstants.WEAPON_MORTAR
		mortar_proj.origin_pos = ship.pos
		mortar_proj.pos = ship.pos
		mortar_proj.prev_pos = ship.pos
		mortar_proj.target_pos = land_pos
		mortar_proj.target_id = target_id
		mortar_proj.target_kind = target_kind
		mortar_proj.flight_t = 0.0
		mortar_proj.duration_t = flight_time
		mortar_proj.damage = float(spec.get("damage", 135.0))
		mortar_proj.aoe_radius = float(spec.get("aoe_radius", 4.5))
		mortar_proj.blocked_by_islands = false
		mortar_proj.is_lobbed = true
		mortar_proj.alive = true
		world.projectiles.append(mortar_proj)

		world.projectile_events.append({
			"proj_id": mortar_proj.id,
			"team": ship.team,
			"proj_kind": GameConstants.WEAPON_MORTAR,
			"origin": ship.pos,
			"vel_or_target": land_pos,
			"flight_t": flight_time,
			"chain_target": Vector2(-1.0, -1.0),
		})
		return

	# Flat leading ballistic (Cannon or Frost Harpoon)
	var proj_speed: float = float(spec.get("proj_speed", 34.0))
	var weapon_range: float = float(spec.get("range", 22.0))
	var fallback_dir: Vector2 = Vector2.from_angle(ship.heading)
	var dir: Vector2 = _compute_intercept_dir(ship.pos, proj_speed, target_pos, target_vel, fallback_dir)

	var proj := WorldState.ProjectileState.new()
	proj.id = world.alloc_id()
	proj.team = ship.team
	proj.source_ship_id = ship.id
	proj.attacker_kind = GameConstants.ATTACKER_HERO
	proj.weapon_id = weapon_id
	proj.proj_kind = weapon_id
	proj.origin_pos = ship.pos
	proj.pos = ship.pos
	proj.prev_pos = ship.pos
	proj.vel = dir * proj_speed
	proj.target_pos = target_pos
	proj.target_id = target_id
	proj.target_kind = target_kind
	proj.flight_t = 0.0
	proj.duration_t = (weapon_range + 8.0) / maxf(proj_speed, 1.0)
	proj.damage = float(spec.get("damage", 55.0))
	proj.radius = 0.35
	proj.slow_pct = float(spec.get("slow_pct", 0.0))
	proj.slow_duration = float(spec.get("slow_duration", 0.0))
	proj.blocked_by_islands = true
	proj.is_lobbed = false
	proj.alive = true
	world.projectiles.append(proj)

	world.projectile_events.append({
		"proj_id": proj.id,
		"team": ship.team,
		"proj_kind": weapon_id,
		"origin": ship.pos,
		"vel_or_target": proj.vel,
		"flight_t": proj.duration_t,
		"chain_target": Vector2(-1.0, -1.0),
	})


static func _compute_intercept_dir(
	shooter_pos: Vector2,
	proj_speed: float,
	target_pos: Vector2,
	target_vel: Vector2,
	fallback_dir: Vector2
) -> Vector2:
	var d: Vector2 = target_pos - shooter_pos
	var d_len_sq: float = d.length_squared()
	if d_len_sq <= 1e-8:
		return fallback_dir.normalized() if fallback_dir.length_squared() > 1e-8 else Vector2.RIGHT

	var a: float = target_vel.length_squared() - proj_speed * proj_speed
	var b: float = 2.0 * d.dot(target_vel)
	var c: float = d_len_sq

	var t_hit: float = -1.0
	if absf(a) < 1e-5:
		if absf(b) > 1e-5:
			t_hit = -c / b
	else:
		var disc: float = b * b - 4.0 * a * c
		if disc >= 0.0:
			var sqrt_disc: float = sqrt(disc)
			var inv_2a: float = 0.5 / a
			var t1: float = (-b - sqrt_disc) * inv_2a
			var t2: float = (-b + sqrt_disc) * inv_2a
			if t1 > 0.0 and t2 > 0.0:
				t_hit = minf(t1, t2)
			elif t1 > 0.0:
				t_hit = t1
			elif t2 > 0.0:
				t_hit = t2

	if t_hit <= 0.0:
		t_hit = sqrt(d_len_sq) / maxf(proj_speed, 1.0)

	var aim_pt: Vector2 = target_pos + target_vel * t_hit
	var aim_vec: Vector2 = aim_pt - shooter_pos
	if aim_vec.length_squared() > 1e-8:
		return aim_vec.normalized()
	return d.normalized()


static func _find_closest_chain_target(
	attacker_team: int,
	primary_pos: Vector2,
	primary_kind: int,
	primary_id: int,
	chain_range: float,
	world: WorldState
) -> Dictionary:
	var best: Dictionary = {}
	var best_dist_sq: float = chain_range * chain_range

	for s in world.ships:
		if not s.alive or s.team == attacker_team:
			continue
		if primary_kind == GameConstants.TARGET_KIND_SHIP and s.id == primary_id:
			continue
		var d_sq: float = primary_pos.distance_squared_to(s.pos)
		if d_sq <= best_dist_sq:
			best_dist_sq = d_sq
			best = {"kind": GameConstants.TARGET_KIND_SHIP, "id": s.id, "obj": s, "pos": s.pos}

	for c in world.creeps:
		if not c.alive or c.team == attacker_team:
			continue
		if primary_kind == GameConstants.TARGET_KIND_CREEP and c.id == primary_id:
			continue
		var d_sq: float = primary_pos.distance_squared_to(c.pos)
		if d_sq <= best_dist_sq:
			best_dist_sq = d_sq
			best = {"kind": GameConstants.TARGET_KIND_CREEP, "id": c.id, "obj": c, "pos": c.pos}

	for st in world.structures:
		if not st.alive or st.team == attacker_team:
			continue
		if primary_kind == GameConstants.TARGET_KIND_STRUCTURE and st.id == primary_id:
			continue
		var d_sq: float = primary_pos.distance_squared_to(st.pos)
		if d_sq <= best_dist_sq:
			best_dist_sq = d_sq
			best = {"kind": GameConstants.TARGET_KIND_STRUCTURE, "id": st.id, "obj": st, "pos": st.pos}

	return best


static func _detonate_mortar(proj: WorldState.ProjectileState, world: WorldState) -> bool:
	var structures_dirty: bool = false
	var aoe_r_sq: float = proj.aoe_radius * proj.aoe_radius

	for s in world.ships:
		if not s.alive or s.team == proj.team:
			continue
		if s.pos.distance_squared_to(proj.target_pos) <= aoe_r_sq:
			_apply_direct_damage(
				GameConstants.TARGET_KIND_SHIP,
				s,
				proj.damage,
				proj.source_ship_id,
				proj.attacker_kind,
				0.0,
				0.0,
				GameConstants.STATUS_AOE,
				world
			)

	for c in world.creeps:
		if not c.alive or c.team == proj.team:
			continue
		if c.pos.distance_squared_to(proj.target_pos) <= aoe_r_sq:
			_apply_direct_damage(
				GameConstants.TARGET_KIND_CREEP,
				c,
				proj.damage,
				proj.source_ship_id,
				proj.attacker_kind,
				0.0,
				0.0,
				GameConstants.STATUS_AOE,
				world
			)

	for st in world.structures:
		if not st.alive or st.team == proj.team:
			continue
		if st.pos.distance_squared_to(proj.target_pos) <= aoe_r_sq:
			if _apply_direct_damage(
				GameConstants.TARGET_KIND_STRUCTURE,
				st,
				proj.damage,
				proj.source_ship_id,
				proj.attacker_kind,
				0.0,
				0.0,
				GameConstants.STATUS_AOE,
				world
			):
				structures_dirty = true

	return structures_dirty


static func _find_earliest_enemy_hit(
	proj: WorldState.ProjectileState,
	world: WorldState,
	spatial: SpatialGrid2D
) -> Dictionary:
	var best_t: float = 2.0
	var best_kind: int = GameConstants.TARGET_KIND_NONE
	var best_obj: RefCounted = null

	for s in world.ships:
		if not s.alive or s.team == proj.team:
			continue
		var t: float = _segment_hits_circle_t(spatial, proj.prev_pos, proj.pos, s.pos, s.radius + proj.radius)
		if t < best_t:
			best_t = t
			best_kind = GameConstants.TARGET_KIND_SHIP
			best_obj = s

	for c in world.creeps:
		if not c.alive or c.team == proj.team:
			continue
		var t: float = _segment_hits_circle_t(spatial, proj.prev_pos, proj.pos, c.pos, c.radius + proj.radius)
		if t < best_t:
			best_t = t
			best_kind = GameConstants.TARGET_KIND_CREEP
			best_obj = c

	for st in world.structures:
		if not st.alive or st.team == proj.team:
			continue
		var t: float = _segment_hits_circle_t(spatial, proj.prev_pos, proj.pos, st.pos, st.radius + proj.radius)
		if t < best_t:
			best_t = t
			best_kind = GameConstants.TARGET_KIND_STRUCTURE
			best_obj = st

	return {
		"t": best_t,
		"kind": best_kind,
		"obj": best_obj,
	}


static func _segment_hits_circle_t(
	spatial: SpatialGrid2D,
	from_pos: Vector2,
	to_pos: Vector2,
	center: Vector2,
	radius: float
) -> float:
	if spatial != null:
		return spatial.segment_hits_circle_t(from_pos, to_pos, center, radius)

	var f: Vector2 = from_pos - center
	var r_sq: float = radius * radius
	if f.length_squared() <= r_sq:
		return 0.0
	var d: Vector2 = to_pos - from_pos
	var a: float = d.length_squared()
	if a <= 1e-10:
		return 2.0
	var b: float = 2.0 * f.dot(d)
	var c: float = f.length_squared() - r_sq
	var disc: float = b * b - 4.0 * a * c
	if disc < 0.0:
		return 2.0
	var sqrt_disc: float = sqrt(disc)
	var inv_2a: float = 0.5 / a
	var t1: float = (-b - sqrt_disc) * inv_2a
	if t1 >= 0.0 and t1 <= 1.0:
		return t1
	var t2: float = (-b + sqrt_disc) * inv_2a
	if t2 >= 0.0 and t2 <= 1.0:
		return t2
	return 2.0


static func _apply_projectile_hit(
	proj: WorldState.ProjectileState,
	hit_kind: int,
	hit_obj: RefCounted,
	world: WorldState
) -> bool:
	return _apply_direct_damage(
		hit_kind,
		hit_obj,
		proj.damage,
		proj.source_ship_id,
		proj.attacker_kind,
		proj.slow_pct,
		proj.slow_duration,
		0,
		world
	)


static func _apply_direct_damage(
	target_kind: int,
	target_obj: RefCounted,
	damage: float,
	source_ship_id: int,
	attacker_kind: int,
	slow_pct: float,
	slow_duration: float,
	base_flags: int,
	world: WorldState
) -> bool:
	## Applies damage + optional slow to a ship, creep, or structure. Returns true if a structure died.
	if target_obj == null or world == null:
		return false

	var flags: int = base_flags
	var bounty: int = 0

	if target_kind == GameConstants.TARGET_KIND_SHIP:
		var ship: ShipState = target_obj as ShipState
		if ship == null or not ship.alive:
			return false

		if slow_pct > 0.0 and slow_duration > 0.0:
			ship.apply_slow(slow_pct, slow_duration)
			flags |= GameConstants.STATUS_SLOWED

		AbilitySystem.notify_damage_taken(ship, attacker_kind, world.match_time, source_ship_id, world)
		ship.hp -= damage
		if ship.hp <= 0.0:
			ship.hp = 0.0
			ship.alive = false
			ship.vel = Vector2.ZERO
			ship.dash_t = 0.0
			ship.recall_channel = 0.0
			ship.slow_pct = 0.0
			ship.slow_t = 0.0
			EconomyLedger.award_hero_kill(world, ship, source_ship_id)

		world.damage_events.append({
			"target_id": ship.id,
			"source_id": source_ship_id,
			"dmg_hp": damage,
			"status_flags": flags,
			"kill_bounty": 0,
			"pos": ship.pos,
		})
		return false

	if target_kind == GameConstants.TARGET_KIND_CREEP:
		var creep: WorldState.CreepState = target_obj as WorldState.CreepState
		if creep == null or not creep.alive:
			return false

		if slow_pct > 0.0 and slow_duration > 0.0:
			creep.apply_slow(slow_pct, slow_duration)
			flags |= GameConstants.STATUS_SLOWED

		creep.hp -= damage
		if creep.hp <= 0.0:
			creep.hp = 0.0
			creep.alive = false
			flags |= GameConstants.STATUS_KILL
			bounty = GameConstants.CREEP_PROX_GOLD + (GameConstants.CREEP_LAST_HIT_BONUS if source_ship_id > 0 else 0)
			EconomyLedger.award_creep_kill(world, creep, source_ship_id)

		world.damage_events.append({
			"target_id": creep.id,
			"source_id": source_ship_id,
			"dmg_hp": damage,
			"status_flags": flags,
			"kill_bounty": bounty,
			"pos": creep.pos,
		})
		return false

	if target_kind == GameConstants.TARGET_KIND_STRUCTURE:
		var st: WorldState.StructureState = target_obj as WorldState.StructureState
		if st == null or not st.alive:
			return false

		st.hp -= damage
		var died: bool = false
		if st.hp <= 0.0:
			st.hp = 0.0
			st.alive = false
			died = true
			flags |= GameConstants.STATUS_KILL

		world.damage_events.append({
			"target_id": st.id,
			"source_id": source_ship_id,
			"dmg_hp": damage,
			"status_flags": flags,
			"kill_bounty": 0,
			"pos": st.pos,
		})
		return died

	return false


static func _evaluate_stronghold_outcome(world: WorldState) -> void:
	if world == null:
		return
	var has_coral: bool = false
	var coral_alive: bool = false
	var has_violet: bool = false
	var violet_alive: bool = false

	for st in world.structures:
		if st.kind != GameConstants.STRUCT_STRONGHOLD:
			continue
		if st.team == GameConstants.TEAM_CORAL:
			has_coral = true
			if st.alive and st.hp > 0.0:
				coral_alive = true
		elif st.team == GameConstants.TEAM_VIOLET:
			has_violet = true
			if st.alive and st.hp > 0.0:
				violet_alive = true

	if not has_coral or not has_violet:
		if has_coral and not coral_alive:
			world.match_phase = GameConstants.MATCH_ENDED
			world.winner_team = GameConstants.TEAM_VIOLET
		elif has_violet and not violet_alive:
			world.match_phase = GameConstants.MATCH_ENDED
			world.winner_team = GameConstants.TEAM_CORAL
		return

	if not coral_alive and not violet_alive:
		world.match_phase = GameConstants.MATCH_ENDED
		world.winner_team = GameConstants.TEAM_NONE
	elif not coral_alive:
		world.match_phase = GameConstants.MATCH_ENDED
		world.winner_team = GameConstants.TEAM_VIOLET
	elif not violet_alive:
		world.match_phase = GameConstants.MATCH_ENDED
		world.winner_team = GameConstants.TEAM_CORAL
