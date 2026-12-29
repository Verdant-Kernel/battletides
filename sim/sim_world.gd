@tool
class_name SimWorld
extends RefCounted
## Pure authoritative fixed-timestep simulation world for BATTLETIDES.
## Coordinates match state, propulsion, collisions, and snapshot/event production.

var world: WorldState
var spatial: SpatialGrid2D
var propulsion: PropulsionModel
var bot_ai: HeroBotAI = HeroBotAI.new()
var pending_commands: Dictionary = {} # ship_id -> PlayerCommand

var _harbors: Dictionary = {}
var _islands: Array[Dictionary] = []


func _init(p_propulsion: PropulsionModel = null) -> void:
	propulsion = p_propulsion if p_propulsion != null else DirectionalInertiaPropulsion.new()
	world = WorldState.new()
	_islands = ArenaLayout.get_islands()
	_harbors = ArenaLayout.get_harbors()
	spatial = SpatialGrid2D.new(_islands, [])


func setup_match(config: Dictionary = {}) -> void:
	## Initializes world state, Sunken Isles geometry, structures, and participating ships.
	world = WorldState.new()
	pending_commands.clear()
	bot_ai.reset()
	_islands = ArenaLayout.get_islands()
	_harbors = ArenaLayout.get_harbors()

	for st_dict in ArenaLayout.get_initial_structures():
		var st := WorldState.StructureState.new()
		st.id = int(st_dict.get("id", 0))
		st.team = int(st_dict.get("team", GameConstants.TEAM_NONE))
		st.kind = int(st_dict.get("kind", GameConstants.STRUCT_TOWER))
		st.lane = int(st_dict.get("lane", -1))
		st.pos = st_dict.get("pos", Vector2.ZERO)
		st.radius = float(st_dict.get("radius", GameConstants.TOWER_RADIUS))
		st.max_hp = float(st_dict.get("max_hp", GameConstants.TOWER_MAX_HP))
		st.hp = st.max_hp
		st.alive = true
		world.structures.append(st)

	spatial = SpatialGrid2D.new(_islands, world.structures)
	world.match_phase = int(config.get("match_phase", GameConstants.MATCH_PLAYING))

	var players: Array = config.get("players", [])
	var fill_bots: bool = bool(config.get("fill_bots", false))
	var default_match_size: int = 1 if (not players.is_empty() and not fill_bots) else 2
	var match_size: int = clampi(int(config.get("match_size", default_match_size)), 1, 3)

	if players.is_empty() and not fill_bots:
		# Default M1 offline sandbox: spawn one Coral Zephyr Sloop and one Violet Ironclad Brig.
		_spawn_ship({
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"slot_idx": 0,
			"is_bot": false,
			"display_name": "Coral Sloop",
		})
		_spawn_ship({
			"id": 2,
			"team": GameConstants.TEAM_VIOLET,
			"hull_id": GameConstants.HULL_BRIG,
			"slot_idx": 0,
			"is_bot": false,
			"display_name": "Violet Brig",
		})
	else:
		var occupied_slots: Dictionary = {
			GameConstants.TEAM_CORAL: {},
			GameConstants.TEAM_VIOLET: {},
		}
		var used_ids: Dictionary = {}
		var team_slot_counts: Dictionary = {
			GameConstants.TEAM_CORAL: 0,
			GameConstants.TEAM_VIOLET: 0,
		}
		for idx in range(players.size()):
			var p_cfg: Dictionary = players[idx]
			var team_id: int = int(p_cfg.get("team", GameConstants.TEAM_CORAL))
			if team_id != GameConstants.TEAM_CORAL and team_id != GameConstants.TEAM_VIOLET:
				team_id = GameConstants.TEAM_CORAL

			var slot_idx: int = int(p_cfg.get("slot_idx", -1))
			var team_occupied: Dictionary = occupied_slots[team_id]
			if slot_idx < 0 or team_occupied.has(slot_idx):
				slot_idx = int(team_slot_counts.get(team_id, 0))
				while team_occupied.has(slot_idx):
					slot_idx += 1
			team_occupied[slot_idx] = true
			team_slot_counts[team_id] = maxi(int(team_slot_counts.get(team_id, 0)), slot_idx + 1)

			var spawn_cfg: Dictionary = p_cfg.duplicate(true)
			var ship_id: int = int(spawn_cfg.get("id", idx + 1))
			while used_ids.has(ship_id) or ship_id <= 0:
				ship_id += 1
			used_ids[ship_id] = true
			spawn_cfg["id"] = ship_id
			spawn_cfg["team"] = team_id
			spawn_cfg["slot_idx"] = slot_idx
			_spawn_ship(spawn_cfg)

		if fill_bots:
			var next_bot_id: int = 1
			for team_id in [GameConstants.TEAM_CORAL, GameConstants.TEAM_VIOLET]:
				var team_occupied: Dictionary = occupied_slots[team_id]
				var team_label: String = "Coral" if team_id == GameConstants.TEAM_CORAL else "Violet"
				for slot_idx in range(match_size):
					if team_occupied.has(slot_idx):
						continue
					while used_ids.has(next_bot_id):
						next_bot_id += 1
					used_ids[next_bot_id] = true
					team_occupied[slot_idx] = true
					var hull_id: int = GameConstants.HULL_SLOOP if (slot_idx % 2) == 0 else GameConstants.HULL_BRIG
					_spawn_ship({
						"id": next_bot_id,
						"team": team_id,
						"hull_id": hull_id,
						"slot_idx": slot_idx,
						"is_bot": true,
						"display_name": "Bot %s %d" % [team_label, slot_idx + 1],
					})

	# Ensure initial ships start cleanly inside arena and free of geometry overlap.
	for ship in world.ships:
		var clamped: Dictionary = spatial.resolve_ship_environment(ship.pos, ship.vel, ship.radius, true)
		ship.pos = clamped["pos"]
		ship.vel = clamped["vel"]
		_update_ship_docked_state(ship)


func submit_command(ship_id: int, cmd: PlayerCommand) -> void:
	## Records the latest steering/aim/ability command for the given ship ID.
	if cmd == null:
		return
	pending_commands[ship_id] = cmd.duplicate_command()


func apply_shop_action(ship_id: int, action_type: int, slot_idx: int, item_id: int) -> bool:
	## Applies a docked Harbor Shop buy, 75% sell-back, or free hull swap request.
	if world == null:
		return false
	var ship: ShipState = world.get_ship_by_id(ship_id)
	if ship == null:
		return false

	var ok: bool = EconomyLedger.apply_shop_action(ship, action_type, slot_idx, item_id)
	if ok and action_type == GameConstants.SHOP_SWAP_HULL:
		var clamped: Dictionary = spatial.resolve_ship_environment(ship.pos, ship.vel, ship.radius, true)
		ship.pos = clamped["pos"]
		ship.vel = clamped["vel"]
	return ok


func set_ship_hull(ship_id: int, new_hull_id: int, preserve_hp_ratio: bool = true) -> bool:
	## Sandbox helper to switch a ship's hull archetype cleanly while clamping environment bounds.
	if world == null:
		return false
	if new_hull_id != GameConstants.HULL_SLOOP and new_hull_id != GameConstants.HULL_BRIG:
		return false
	var ship: ShipState = world.get_ship_by_id(ship_id)
	if ship == null:
		return false
	ship.apply_hull_stats(new_hull_id, preserve_hp_ratio)
	var clamped: Dictionary = spatial.resolve_ship_environment(ship.pos, ship.vel, ship.radius, true)
	ship.pos = clamped["pos"]
	ship.vel = clamped["vel"]
	return true


func step(dt: float = GameConstants.SIM_DT) -> void:
	## Advances the authoritative world simulation by dt seconds.
	if world == null or world.match_phase != GameConstants.MATCH_PLAYING or dt <= 0.0:
		return

	world.tick += 1
	world.match_time += dt

	EconomyLedger.step_passive_and_harbor(world, dt)

	for ship in world.ships:
		if not ship.is_bot or not ship.alive:
			continue
		var bot_cmd: PlayerCommand = bot_ai.compute_command(ship, world, spatial, dt)
		if bot_cmd != null:
			pending_commands[ship.id] = bot_cmd
		if ship.docked:
			bot_ai.try_harbor_shop(ship)

	var alive_ships: Array[ShipState] = []
	for ship in world.ships:
		if ship.slow_t > 0.0:
			ship.slow_t = maxf(0.0, ship.slow_t - dt)
			if ship.slow_t <= 0.0:
				ship.slow_pct = 0.0

		if not ship.alive:
			ship.docked = false
			continue

		alive_ships.append(ship)
		var cmd: PlayerCommand = pending_commands.get(ship.id, null)

		AbilitySystem.step_ship_abilities(ship, cmd, world, spatial, dt)
		propulsion.step(ship, cmd, dt)

		var env_res: Dictionary = spatial.resolve_ship_environment(ship.pos, ship.vel, ship.radius, true)
		ship.pos = env_res["pos"]
		ship.vel = env_res["vel"]

	# Resolve ship-ship collisions (two passes) and re-clamp against islands, structures, and bounds.
	var alive_count: int = alive_ships.size()
	if alive_count > 1:
		for _pass_idx in range(2):
			for i in range(alive_count):
				var ship_a: ShipState = alive_ships[i]
				for j in range(i + 1, alive_count):
					var ship_b: ShipState = alive_ships[j]
					var pair_res: Dictionary = spatial.resolve_ship_pair(
						ship_a.pos,
						ship_a.radius,
						ship_b.pos,
						ship_b.radius
					)
					ship_a.pos = pair_res["a_pos"]
					ship_b.pos = pair_res["b_pos"]

		for ship in alive_ships:
			var clamp_res: Dictionary = spatial.resolve_ship_environment(ship.pos, ship.vel, ship.radius, true)
			ship.pos = clamp_res["pos"]
			ship.vel = clamp_res["vel"]

	# Refresh post-movement / post-recall docked state.
	for ship in alive_ships:
		_update_ship_docked_state(ship)

	CreepAI.step_waves_and_creeps(world, spatial, dt)

	for ship in alive_ships:
		AutoFireSystem.step_ship_weapons(ship, world, spatial, dt)

	CreepAI.step_structures(world, spatial, dt)
	AutoFireSystem.step_projectiles(world, spatial, dt)

	spatial.update_structures(world.structures)
	var coral_alive: bool = true
	var violet_alive: bool = true
	for st in world.structures:
		if st.kind == GameConstants.STRUCT_STRONGHOLD and (not st.alive or st.hp <= 0.0):
			st.alive = false
			st.hp = 0.0
			if st.team == GameConstants.TEAM_CORAL:
				coral_alive = false
			elif st.team == GameConstants.TEAM_VIOLET:
				violet_alive = false

	if not coral_alive and not violet_alive:
		world.match_phase = GameConstants.MATCH_ENDED
		world.winner_team = GameConstants.TEAM_NONE
	elif not coral_alive:
		world.match_phase = GameConstants.MATCH_ENDED
		world.winner_team = GameConstants.TEAM_VIOLET
	elif not violet_alive:
		world.match_phase = GameConstants.MATCH_ENDED
		world.winner_team = GameConstants.TEAM_CORAL


func build_snapshot() -> WorldState.WorldSnapshot:
	if world == null:
		return WorldState.WorldSnapshot.new()
	return world.build_snapshot()


func drain_events() -> Dictionary:
	if world == null:
		return {
			"projectile_events": [],
			"damage_events": [],
			"ability_events": [],
		}
	return world.drain_events()


func _spawn_ship(cfg: Dictionary) -> ShipState:
	var ship := ShipState.new()
	ship.id = int(cfg.get("id", world.alloc_id()))
	ship.peer_id = int(cfg.get("peer_id", 0))
	ship.team = int(cfg.get("team", GameConstants.TEAM_CORAL))
	ship.slot_idx = int(cfg.get("slot_idx", 0))
	ship.is_bot = bool(cfg.get("is_bot", false))
	ship.display_name = String(cfg.get("display_name", "Ship %d" % ship.id))

	var hull_id: int = int(cfg.get("hull_id", GameConstants.HULL_SLOOP))
	ship.apply_hull_stats(hull_id, false)

	var spawn_pose: Dictionary = ArenaLayout.get_spawn_pose(ship.team, ship.slot_idx)
	ship.pos = cfg.get("pos", spawn_pose["pos"])
	ship.heading = float(cfg.get("heading", spawn_pose["heading"]))
	ship.vel = Vector2.ZERO

	if cfg.has("weapons"):
		var custom_weapons: Array = cfg["weapons"]
		for slot_i in range(mini(custom_weapons.size(), GameConstants.MAX_WEAPON_SLOTS)):
			ship.weapons[slot_i] = int(custom_weapons[slot_i])

	world.next_entity_id = maxi(world.next_entity_id, ship.id + 1)
	world.ships.append(ship)
	return ship


func _update_ship_docked_state(ship: ShipState) -> void:
	var harbor: Dictionary = _harbors.get(ship.team, {})
	if harbor.is_empty():
		ship.docked = false
		return
	var harbor_pos: Vector2 = harbor["pos"]
	var harbor_radius: float = float(harbor["radius"])
	ship.docked = ship.pos.distance_to(harbor_pos) <= harbor_radius
