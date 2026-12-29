@tool
class_name EconomyLedger
extends RefCounted
## Pure simulation economy, Harbor docking/repair, respawn, bounty, and shop ledger.


static func step_passive_and_harbor(world: WorldState, dt: float) -> void:
	## Advances passive gold trickle, dead-hero respawn timers, and allied Harbor repair.
	if world == null or dt <= 0.0:
		return

	var harbors: Dictionary = ArenaLayout.get_harbors()
	for ship in world.ships:
		ship.gold += GameConstants.GOLD_TRICKLE_PER_SEC * dt

		if not ship.alive:
			ship.docked = false
			ship.respawn_t = maxf(0.0, ship.respawn_t - dt)
			if ship.respawn_t <= 0.0:
				var pose: Dictionary = ArenaLayout.get_spawn_pose(ship.team, ship.slot_idx)
				ship.pos = pose["pos"]
				ship.heading = float(pose["heading"])
				ship.vel = Vector2.ZERO
				ship.hp = ship.max_hp
				ship.alive = true
				ship.respawn_t = 0.0
				ship.slow_t = 0.0
				ship.slow_pct = 0.0
				ship.recall_channel = 0.0
				ship.dash_t = 0.0
				ship.dash_dir = Vector2.ZERO
				ship.last_damager_ship_id = 0
				ship.last_damager_time = -999.0
				ship.last_damaged_by_hero_or_struct_t = -999.0
				ship.recent_hero_damagers.clear()
				_refresh_harbor_docked(ship, harbors)
			continue

		_refresh_harbor_docked(ship, harbors)
		if ship.docked and ship.hp < ship.max_hp:
			ship.hp = minf(ship.max_hp, ship.hp + ship.max_hp * GameConstants.HARBOR_HEAL_RATE * dt)


static func award_creep_kill(
	world: WorldState,
	creep: WorldState.CreepState,
	killer_ship_id: int
) -> void:
	## Grants 25 g proximity credit to nearby allied heroes and +6 g last-hit bonus to killer.
	if world == null or creep == null:
		return

	creep.alive = false
	creep.hp = 0.0

	var allied_team: int = GameConstants.get_opposite_team(creep.team)
	var killer_got_proximity: bool = false

	for ship in world.ships:
		if not ship.alive or ship.team != allied_team:
			continue
		if ship.pos.distance_to(creep.pos) <= GameConstants.CREEP_PROX_RADIUS:
			ship.gold += float(GameConstants.CREEP_PROX_GOLD)
			if ship.id == killer_ship_id:
				killer_got_proximity = true

	if killer_ship_id > 0:
		var killer: ShipState = world.get_ship_by_id(killer_ship_id)
		if killer != null and killer.team == allied_team:
			if killer_got_proximity:
				killer.gold += float(GameConstants.CREEP_LAST_HIT_BONUS)
			else:
				killer.gold += float(GameConstants.CREEP_PROX_GOLD + GameConstants.CREEP_LAST_HIT_BONUS)


static func award_hero_kill(
	world: WorldState,
	victim: ShipState,
	killer_ship_id: int
) -> void:
	## Marks victim dead, applies gold loss & respawn scaling, and awards kill/assist bounties.
	if world == null or victim == null:
		return

	victim.alive = false
	victim.hp = 0.0
	victim.deaths += 1
	victim.docked = false
	victim.recall_channel = 0.0
	victim.dash_t = 0.0
	victim.slow_t = 0.0
	victim.slow_pct = 0.0

	var penalty: int = mini(
		GameConstants.DEATH_GOLD_LOSS_CAP,
		int(floor(victim.gold * GameConstants.DEATH_GOLD_LOSS_RATE))
	)
	victim.gold = maxf(0.0, victim.gold - float(penalty))
	victim.respawn_t = GameConstants.get_respawn_duration(world.match_time)

	var effective_killer: ShipState = null
	var effective_killer_id: int = 0

	if killer_ship_id > 0:
		var direct_killer: ShipState = world.get_ship_by_id(killer_ship_id)
		if direct_killer != null and direct_killer.id != victim.id and direct_killer.team != victim.team:
			effective_killer = direct_killer
			effective_killer_id = direct_killer.id

	if effective_killer == null and victim.last_damager_ship_id > 0:
		if world.match_time - victim.last_damager_time <= GameConstants.ASSIST_WINDOW_SEC:
			var recent_killer: ShipState = world.get_ship_by_id(victim.last_damager_ship_id)
			if recent_killer != null and recent_killer.id != victim.id and recent_killer.team != victim.team:
				effective_killer = recent_killer
				effective_killer_id = recent_killer.id

	if effective_killer == null and not victim.recent_hero_damagers.is_empty():
		var best_time: float = -INF
		for damager_key in victim.recent_hero_damagers.keys():
			var dmg_time: float = float(victim.recent_hero_damagers[damager_key])
			if world.match_time - dmg_time <= GameConstants.ASSIST_WINDOW_SEC and dmg_time > best_time:
				var candidate: ShipState = world.get_ship_by_id(int(damager_key))
				if candidate != null and candidate.id != victim.id and candidate.team != victim.team:
					best_time = dmg_time
					effective_killer = candidate
					effective_killer_id = candidate.id

	var bounty_awarded: int = 0
	if effective_killer != null:
		effective_killer.kills += 1
		effective_killer.gold += float(GameConstants.HERO_KILL_GOLD)
		bounty_awarded = GameConstants.HERO_KILL_GOLD

	var assist_ships: Array[ShipState] = []
	for damager_key in victim.recent_hero_damagers.keys():
		var damager_id: int = int(damager_key)
		if damager_id == effective_killer_id:
			continue
		var dmg_time: float = float(victim.recent_hero_damagers[damager_key])
		if world.match_time - dmg_time > GameConstants.ASSIST_WINDOW_SEC:
			continue
		var assister: ShipState = world.get_ship_by_id(damager_id)
		if assister != null and assister.id != victim.id and assister.team != victim.team:
			assist_ships.append(assister)

	if not assist_ships.is_empty():
		@warning_ignore("integer_division")
		var assist_share: int = int(GameConstants.HERO_ASSIST_POOL / assist_ships.size())
		for assister in assist_ships:
			assister.assists += 1
			assister.gold += float(assist_share)

	world.damage_events.append({
		"target_id": victim.id,
		"source_id": effective_killer_id,
		"dmg_hp": 0.0,
		"status_flags": GameConstants.STATUS_KILL,
		"kill_bounty": bounty_awarded,
		"pos": victim.pos,
	})

	victim.recent_hero_damagers.clear()
	victim.last_damager_ship_id = 0
	victim.last_damager_time = -999.0


static func apply_shop_action(
	ship: ShipState,
	action_type: int,
	slot_idx: int,
	item_id: int
) -> bool:
	## Executes a Harbor Shop buy, 75% sell-back, or free hull swap while alive and docked.
	if ship == null or not ship.alive or not ship.docked:
		return false

	if action_type == GameConstants.SHOP_BUY:
		if item_id < GameConstants.WEAPON_CANNON or item_id > GameConstants.WEAPON_COIL:
			return false
		var target_slot: int = -1
		if slot_idx >= 0 and slot_idx < GameConstants.MAX_WEAPON_SLOTS and ship.weapons[slot_idx] == GameConstants.WEAPON_NONE:
			target_slot = slot_idx
		else:
			for i in range(GameConstants.MAX_WEAPON_SLOTS):
				if ship.weapons[i] == GameConstants.WEAPON_NONE:
					target_slot = i
					break
		if target_slot == -1:
			return false

		var weapon_spec: Dictionary = GameConstants.get_weapon(item_id)
		var cost: int = int(weapon_spec.get("cost", 0))
		if cost <= 0 or ship.get_gold_int() < cost:
			return false

		ship.gold -= float(cost)
		ship.weapons[target_slot] = item_id
		ship.weapon_cds[target_slot] = 0.0
		return true

	if action_type == GameConstants.SHOP_SELL:
		if slot_idx < 0 or slot_idx >= GameConstants.MAX_WEAPON_SLOTS:
			return false
		var existing_id: int = ship.weapons[slot_idx]
		if existing_id == GameConstants.WEAPON_NONE:
			return false
		var refund: int = GameConstants.get_weapon_sell_value(existing_id)
		ship.gold += float(refund)
		ship.weapons[slot_idx] = GameConstants.WEAPON_NONE
		ship.weapon_cds[slot_idx] = 0.0
		return true

	if action_type == GameConstants.SHOP_SWAP_HULL:
		if item_id != GameConstants.HULL_SLOOP and item_id != GameConstants.HULL_BRIG:
			return false
		if ship.hull_id == item_id:
			return false
		ship.apply_hull_stats(item_id, true)
		return true

	return false


static func _refresh_harbor_docked(ship: ShipState, harbors: Dictionary) -> void:
	var harbor: Dictionary = harbors.get(ship.team, {})
	if harbor.is_empty():
		ship.docked = false
		return
	var harbor_pos: Vector2 = harbor["pos"]
	var harbor_radius: float = float(harbor["radius"])
	ship.docked = ship.pos.distance_to(harbor_pos) <= harbor_radius
