@tool
class_name AbilitySystem
extends RefCounted
## Pure simulation system for hero hull actives (Gale Surge, Tidal Anchor) and Harbor Recall.


static func notify_damage_taken(
	ship: ShipState,
	attacker_kind: int,
	match_time: float,
	source_ship_id: int = 0,
	world: WorldState = null
) -> void:
	## Records recent hero damagers for kill/assist attribution and cancels Harbor Recall
	## when struck by an enemy hero, Defense Tower, or Stronghold. Creep damage never cancels Recall.
	if ship == null:
		return

	if source_ship_id > 0 and source_ship_id != ship.id:
		ship.last_damager_ship_id = source_ship_id
		ship.last_damager_time = match_time
		ship.recent_hero_damagers[source_ship_id] = match_time

	if (
		attacker_kind == GameConstants.ATTACKER_HERO
		or attacker_kind == GameConstants.ATTACKER_TOWER
		or attacker_kind == GameConstants.ATTACKER_STRONGHOLD
	):
		ship.last_damaged_by_hero_or_struct_t = match_time
		if ship.recall_channel > 0.0:
			ship.recall_channel = 0.0
			ship.recall_cd = GameConstants.RECALL_INTERRUPT_CD
			if world != null:
				world.ability_events.append({
					"ship_id": ship.id,
					"ability_id": GameConstants.ABILITY_EVENT_RECALL_CANCEL,
					"origin": ship.pos,
					"target": ship.pos,
				})


static func step_ship_abilities(
	ship: ShipState,
	cmd: PlayerCommand,
	world: WorldState,
	spatial: SpatialGrid2D,
	dt: float
) -> void:
	## Updates hull active and recall cooldowns, advances active Recall channels,
	## and triggers rising-edge hull actives or Harbor Recall casts.
	if ship == null or dt <= 0.0:
		return

	ship.hull_cd = maxf(0.0, ship.hull_cd - dt)
	ship.recall_cd = maxf(0.0, ship.recall_cd - dt)

	var ability_mask: int = cmd.ability_mask if cmd != null else 0
	if not ship.alive:
		ship.recall_channel = 0.0
		ship.prev_ability_mask = ability_mask
		return

	var hull_pressed: bool = (ability_mask & GameConstants.ABILITY_MASK_HULL) != 0
	var prev_hull_pressed: bool = (ship.prev_ability_mask & GameConstants.ABILITY_MASK_HULL) != 0
	var hull_just_pressed: bool = hull_pressed and not prev_hull_pressed

	var recall_pressed: bool = (ability_mask & GameConstants.ABILITY_MASK_RECALL) != 0
	var prev_recall_pressed: bool = (ship.prev_ability_mask & GameConstants.ABILITY_MASK_RECALL) != 0
	var recall_just_pressed: bool = recall_pressed and not prev_recall_pressed

	if ship.recall_channel > 0.0:
		ship.recall_channel += dt
		if ship.recall_channel + 1e-4 >= GameConstants.RECALL_CHANNEL_TIME:
			_complete_recall(ship, world, spatial)
		# Hull actives are blocked while channeling Harbor Recall.
		ship.prev_ability_mask = ability_mask
		return

	if recall_just_pressed and ship.recall_cd <= 0.0 and not ship.docked:
		ship.recall_channel = maxf(dt, 0.001)
		ship.dash_t = 0.0
		if world != null:
			world.ability_events.append({
				"ship_id": ship.id,
				"ability_id": GameConstants.ABILITY_EVENT_RECALL_START,
				"origin": ship.pos,
				"target": ship.pos,
			})
		ship.prev_ability_mask = ability_mask
		return

	if hull_just_pressed and ship.hull_cd <= 0.0:
		if ship.hull_id == GameConstants.HULL_SLOOP:
			_trigger_gale_surge(ship, cmd, world)
		elif ship.hull_id == GameConstants.HULL_BRIG:
			_trigger_tidal_anchor(ship, cmd, world)

	ship.prev_ability_mask = ability_mask


static func _complete_recall(
	ship: ShipState,
	world: WorldState,
	spatial: SpatialGrid2D
) -> void:
	var origin_pos: Vector2 = ship.pos
	var chosen_pose: Dictionary = _pick_open_spawn_pose(ship, world)
	ship.pos = chosen_pose["pos"]
	ship.heading = float(chosen_pose["heading"])
	ship.vel = Vector2.ZERO
	ship.dash_t = 0.0
	ship.recall_channel = 0.0
	ship.recall_cd = GameConstants.RECALL_CD
	ship.docked = true

	if spatial != null:
		var clamped: Dictionary = spatial.resolve_ship_environment(ship.pos, ship.vel, ship.radius, true)
		ship.pos = clamped["pos"]
		ship.vel = clamped["vel"]

	if world != null:
		world.ability_events.append({
			"ship_id": ship.id,
			"ability_id": GameConstants.ABILITY_EVENT_RECALL_COMPLETE,
			"origin": origin_pos,
			"target": ship.pos,
		})


static func _pick_open_spawn_pose(ship: ShipState, world: WorldState) -> Dictionary:
	var primary_pose: Dictionary = ArenaLayout.get_spawn_pose(ship.team, ship.slot_idx)
	if world == null:
		return primary_pose

	if _is_spawn_pose_clear(primary_pose["pos"], ship, world):
		return primary_pose

	for offset in range(1, 3):
		var candidate_slot: int = posmod(ship.slot_idx + offset, 3)
		var candidate_pose: Dictionary = ArenaLayout.get_spawn_pose(ship.team, candidate_slot)
		if _is_spawn_pose_clear(candidate_pose["pos"], ship, world):
			return candidate_pose

	return primary_pose


static func _is_spawn_pose_clear(pos: Vector2, ship: ShipState, world: WorldState) -> bool:
	for other in world.ships:
		if other.id == ship.id or not other.alive:
			continue
		var min_dist: float = ship.radius + other.radius
		if pos.distance_squared_to(other.pos) < min_dist * min_dist:
			return false
	return true


static func _trigger_gale_surge(
	ship: ShipState,
	cmd: PlayerCommand,
	world: WorldState
) -> void:
	var aim: Vector2 = cmd.aim_vec.limit_length(1.0) if cmd != null else Vector2.ZERO
	var dir: Vector2 = Vector2.from_angle(ship.heading)
	if aim.length() >= GameConstants.AIM_DEADZONE:
		dir = aim.normalized()

	ship.dash_dir = dir
	ship.dash_speed = GameConstants.GALE_SURGE_SPEED
	ship.dash_t = GameConstants.GALE_SURGE_DURATION
	ship.heading = dir.angle()
	ship.hull_cd = GameConstants.GALE_SURGE_CD

	if world != null:
		world.ability_events.append({
			"ship_id": ship.id,
			"ability_id": GameConstants.ABILITY_EVENT_GALE_SURGE,
			"origin": ship.pos,
			"target": ship.pos + dir * GameConstants.GALE_SURGE_DISTANCE,
		})


static func _trigger_tidal_anchor(
	ship: ShipState,
	cmd: PlayerCommand,
	world: WorldState
) -> void:
	var impact_pos: Vector2 = _resolve_tidal_anchor_target(ship, cmd, world)
	ship.hull_cd = GameConstants.TIDAL_ANCHOR_CD

	if world != null:
		var aoe_r_sq: float = GameConstants.TIDAL_ANCHOR_AOE_RADIUS * GameConstants.TIDAL_ANCHOR_AOE_RADIUS
		var match_t: float = world.match_time

		for enemy_ship in world.ships:
			if not enemy_ship.alive or enemy_ship.team == ship.team:
				continue
			if enemy_ship.pos.distance_squared_to(impact_pos) > aoe_r_sq:
				continue

			enemy_ship.apply_slow(GameConstants.TIDAL_ANCHOR_SLOW_PCT, GameConstants.TIDAL_ANCHOR_SLOW_DUR)
			notify_damage_taken(enemy_ship, GameConstants.ATTACKER_HERO, match_t, ship.id, world)
			enemy_ship.hp -= GameConstants.TIDAL_ANCHOR_DAMAGE

			var flags: int = GameConstants.STATUS_AOE | GameConstants.STATUS_SLOWED
			if enemy_ship.hp <= 0.0:
				enemy_ship.hp = 0.0
				enemy_ship.alive = false
				enemy_ship.vel = Vector2.ZERO
				enemy_ship.dash_t = 0.0
				enemy_ship.recall_channel = 0.0
				enemy_ship.slow_pct = 0.0
				enemy_ship.slow_t = 0.0
				EconomyLedger.award_hero_kill(world, enemy_ship, ship.id)

			world.damage_events.append({
				"target_id": enemy_ship.id,
				"source_id": ship.id,
				"dmg_hp": GameConstants.TIDAL_ANCHOR_DAMAGE,
				"status_flags": flags,
				"kill_bounty": 0,
				"pos": enemy_ship.pos,
			})

		for enemy_creep in world.creeps:
			if not enemy_creep.alive or enemy_creep.team == ship.team:
				continue
			if enemy_creep.pos.distance_squared_to(impact_pos) > aoe_r_sq:
				continue

			enemy_creep.apply_slow(GameConstants.TIDAL_ANCHOR_SLOW_PCT, GameConstants.TIDAL_ANCHOR_SLOW_DUR)
			enemy_creep.hp -= GameConstants.TIDAL_ANCHOR_DAMAGE

			var creep_flags: int = GameConstants.STATUS_AOE | GameConstants.STATUS_SLOWED
			var creep_bounty: int = 0
			if enemy_creep.hp <= 0.0:
				enemy_creep.hp = 0.0
				enemy_creep.alive = false
				creep_flags |= GameConstants.STATUS_KILL
				creep_bounty = GameConstants.CREEP_PROX_GOLD + GameConstants.CREEP_LAST_HIT_BONUS
				EconomyLedger.award_creep_kill(world, enemy_creep, ship.id)

			world.damage_events.append({
				"target_id": enemy_creep.id,
				"source_id": ship.id,
				"dmg_hp": GameConstants.TIDAL_ANCHOR_DAMAGE,
				"status_flags": creep_flags,
				"kill_bounty": creep_bounty,
				"pos": enemy_creep.pos,
			})

		world.ability_events.append({
			"ship_id": ship.id,
			"ability_id": GameConstants.ABILITY_EVENT_TIDAL_ANCHOR,
			"origin": ship.pos,
			"target": impact_pos,
		})


static func _resolve_tidal_anchor_target(
	ship: ShipState,
	cmd: PlayerCommand,
	world: WorldState
) -> Vector2:
	var aim: Vector2 = cmd.aim_vec.limit_length(1.0) if cmd != null else Vector2.ZERO
	if aim.length() >= GameConstants.AIM_DEADZONE:
		var offset: Vector2 = (aim * GameConstants.TIDAL_ANCHOR_CAST_RANGE).limit_length(GameConstants.TIDAL_ANCHOR_CAST_RANGE)
		return ship.pos + offset

	if world != null:
		var best_dist_sq: float = GameConstants.TIDAL_ANCHOR_CAST_RANGE * GameConstants.TIDAL_ANCHOR_CAST_RANGE
		var best_offset: Vector2 = Vector2.ZERO
		var found: bool = false

		for enemy_ship in world.ships:
			if not enemy_ship.alive or enemy_ship.team == ship.team:
				continue
			var d_sq: float = ship.pos.distance_squared_to(enemy_ship.pos)
			if d_sq <= best_dist_sq:
				best_dist_sq = d_sq
				best_offset = (enemy_ship.pos - ship.pos).limit_length(GameConstants.TIDAL_ANCHOR_CAST_RANGE)
				found = true

		for enemy_creep in world.creeps:
			if not enemy_creep.alive or enemy_creep.team == ship.team:
				continue
			var d_sq: float = ship.pos.distance_squared_to(enemy_creep.pos)
			if d_sq <= best_dist_sq:
				best_dist_sq = d_sq
				best_offset = (enemy_creep.pos - ship.pos).limit_length(GameConstants.TIDAL_ANCHOR_CAST_RANGE)
				found = true

		if found:
			return ship.pos + best_offset

	return ship.pos
