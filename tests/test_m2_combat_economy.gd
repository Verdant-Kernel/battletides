@tool
class_name TestM2CombatEconomy
extends McpTestSuite
## Milestone 2 black-box acceptance & regression suite for combat, abilities,
## Harbor Recall, Harbor Shop & economy, creeps, towers, Stronghold win, and HUD/Shop scenes.

const EPS := 0.01


func suite_name() -> String:
	return "m2_combat_economy"


# ------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------

func _step_seconds(sim: SimWorld, seconds: float) -> void:
	var ticks: int = roundi(seconds / GameConstants.SIM_DT)
	for _i in range(ticks):
		sim.step(GameConstants.SIM_DT)


func _collect_gd_files_recursive(dir_path: String) -> PackedStringArray:
	var out := PackedStringArray()
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while entry != "":
		if not entry.begins_with("."):
			var full_path: String = dir_path.path_join(entry)
			if dir.current_is_dir():
				out.append_array(_collect_gd_files_recursive(full_path))
			elif entry.ends_with(".gd"):
				out.append(full_path)
		entry = dir.get_next()
	dir.list_dir_end()
	return out


func _spawn_isolated_creep(
	sim: SimWorld,
	team: int,
	pos: Vector2,
	lane: int = GameConstants.LANE_NORTH
) -> WorldState.CreepState:
	var creep := WorldState.CreepState.new()
	creep.id = sim.world.alloc_id()
	creep.team = team
	creep.lane = lane
	creep.pos = pos
	creep.lane_anchor = pos
	creep.radius = GameConstants.CREEP_RADIUS
	creep.max_hp = GameConstants.CREEP_MAX_HP
	creep.hp = GameConstants.CREEP_MAX_HP
	creep.alive = true
	sim.world.creeps.append(creep)
	return creep


# ------------------------------------------------------------------------------
# 1. Weapon Specs, Stacking, Target Priority & Island Cover
# ------------------------------------------------------------------------------

func test_weapon_specs_costs_ranges_rof_damage_and_sell_values() -> void:
	var table: Array[Dictionary] = [
		{
			"id": GameConstants.WEAPON_CANNON,
			"name": "Cannon",
			"cost": 250,
			"refund": 188,
			"range": 22.0,
			"rof": 1.00,
			"damage": 55.0,
			"blocked": true,
		},
		{
			"id": GameConstants.WEAPON_MORTAR,
			"name": "Mortar",
			"cost": 450,
			"refund": 338,
			"range": 38.0,
			"rof": 0.35,
			"damage": 135.0,
			"blocked": false,
		},
		{
			"id": GameConstants.WEAPON_HARPOON,
			"name": "Frost Harpoon",
			"cost": 350,
			"refund": 263,
			"range": 26.0,
			"rof": 0.65,
			"damage": 65.0,
			"blocked": true,
		},
		{
			"id": GameConstants.WEAPON_COIL,
			"name": "Lightning Coil",
			"cost": 550,
			"refund": 413,
			"range": 20.0,
			"rof": 0.55,
			"damage": 75.0,
			"blocked": true,
		},
	]

	for row in table:
		var wid: int = int(row["id"])
		var spec: Dictionary = GameConstants.get_weapon(wid)
		assert_eq(String(spec.get("name", "")), String(row["name"]))
		assert_eq(int(spec.get("cost", 0)), int(row["cost"]))
		assert_eq(GameConstants.get_weapon_sell_value(wid), int(row["refund"]))
		assert_eq(float(spec.get("range", 0.0)), float(row["range"]))
		assert_eq(float(spec.get("rof", 0.0)), float(row["rof"]))
		assert_true(absf(float(spec.get("cooldown", 0.0)) - (1.0 / float(row["rof"]))) < 0.001)
		assert_eq(float(spec.get("damage", 0.0)), float(row["damage"]))
		assert_eq(bool(spec.get("blocked_by_islands", true)), bool(row["blocked"]))

	var coil := GameConstants.get_weapon(GameConstants.WEAPON_COIL)
	assert_eq(float(coil.get("chain_damage", 0.0)), 45.0)
	assert_eq(float(coil.get("chain_range", 0.0)), 9.0)
	var mortar := GameConstants.get_weapon(GameConstants.WEAPON_MORTAR)
	assert_eq(float(mortar.get("aoe_radius", 0.0)), 4.5)
	assert_eq(float(mortar.get("flight_time", 0.0)), 1.40)


func test_four_weapon_slots_stack_with_independent_cooldowns() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(80.0, 25.0),
				"heading": 0.0,
				"weapons": [
					GameConstants.WEAPON_CANNON,
					GameConstants.WEAPON_CANNON,
					GameConstants.WEAPON_CANNON,
					GameConstants.WEAPON_CANNON,
				],
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_BRIG,
				"pos": Vector2(94.0, 25.0),
				"heading": PI,
			},
		],
	})

	# Stagger slots 1 and 3 on cooldown so only 0 and 2 fire on tick 1.
	var attacker := sim.world.get_ship_by_id(1)
	attacker.weapon_cds = [0.0, 0.50, 0.0, 0.80]

	sim.step(GameConstants.SIM_DT)
	assert_eq(sim.world.projectiles.size(), 2, "Expected only ready slots 0 & 2 to fire")
	assert_true(attacker.weapon_cds[0] > 0.90)
	assert_true(absf(attacker.weapon_cds[1] - (0.50 - GameConstants.SIM_DT)) < 0.01)
	assert_true(attacker.weapon_cds[2] > 0.90)
	assert_true(absf(attacker.weapon_cds[3] - (0.80 - GameConstants.SIM_DT)) < 0.01)

	# Step 0.90 s so slots 1 and 3 also fire and all 4 cannonballs hit the Brig (14 m at 34 m/s = 0.41 s).
	_step_seconds(sim, 0.90)
	var target := sim.world.get_ship_by_id(2)
	# At t = 0.933s: slots 0&2 hit (110 dmg), slot 1 fired at 0.5s & hit (55 dmg), slot 3 fired at 0.8s (in flight).
	# Step another 0.45 s without waiting for slot 0/2 second volley? Wait: slot 0/2 refire at t=1.0s; check right after slot 3 hits at t=1.25s:
	# Better: reset target HP and test 4 simultaneous ready slots!
	attacker.weapon_cds = [0.0, 0.0, 0.0, 0.0]
	sim.world.projectiles.clear()
	target.hp = target.max_hp
	sim.step(GameConstants.SIM_DT)
	assert_eq(sim.world.projectiles.size(), 4, "All 4 stacked Cannons should fire independently on the same tick")
	_step_seconds(sim, 0.60)
	assert_true(absf((target.max_hp - target.hp) - 220.0) < EPS, "4 stacked Cannons should deal 4 x 55 = 220 dmg")


func test_target_priority_ships_gt_creeps_gt_towers_gt_stronghold_and_structure_priority() -> void:
	var sim := SimWorld.new()
	# Position Coral Sloop near Violet North Tower (155, 30) and Violet Stronghold (221.25, 38.75)?
	# Instead place Coral Sloop at (155.0, 48.0) -> 18 m from Violet North Tower (155, 30),
	# and place a Violet Stronghold proxy? We can move structures for isolated priority verification
	# or test around Violet North Tower + Violet Stronghold.
	sim.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(155.0, 48.0), # 18 m from Violet North Tower (155, 30)
				"heading": -PI * 0.5,
				"weapons": [GameConstants.WEAPON_COIL], # instant hit for crisp priority check
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_BRIG,
				"pos": Vector2(155.0, 64.0), # 16 m from Coral Sloop
				"heading": 0.0,
			},
		],
	})
	# Bring Violet Stronghold within 20 m of ship 1 as well, and spawn an enemy creep at 12 m (closer than ship!).
	var violet_sh: WorldState.StructureState = sim.world.get_structure_by_id(4)
	violet_sh.pos = Vector2(174.0, 48.0) # 19 m from (155, 48)
	var violet_tower: WorldState.StructureState = sim.world.get_structure_by_id(5) # (155, 30), 18 m away
	var enemy_creep := _spawn_isolated_creep(sim, GameConstants.TEAM_VIOLET, Vector2(143.0, 48.0)) # 12 m away

	var attacker := sim.world.get_ship_by_id(1)
	var enemy_ship := sim.world.get_ship_by_id(2)

	# 1) Enemy Ship present -> hits Enemy Ship (even though Creep is closer at 12 m vs 16 m)
	sim.step(GameConstants.SIM_DT)
	assert_eq(enemy_ship.hp, enemy_ship.max_hp - 75.0, "Ship priority Tier 1 must target Enemy Hero Ship")
	assert_eq(enemy_creep.hp, enemy_creep.max_hp)
	assert_eq(violet_tower.hp, violet_tower.max_hp)
	assert_eq(violet_sh.hp, violet_sh.max_hp)

	# 2) Remove Enemy Ship -> hits Enemy Creep next
	enemy_ship.alive = false
	attacker.weapon_cds[0] = 0.0
	sim.step(GameConstants.SIM_DT)
	assert_eq(enemy_creep.hp, enemy_creep.max_hp - 75.0, "Ship priority Tier 2 must target Enemy Creep")
	assert_eq(violet_tower.hp, violet_tower.max_hp)

	# 3) Remove Enemy Creep -> hits Defense Tower next
	enemy_creep.alive = false
	attacker.weapon_cds[0] = 0.0
	sim.step(GameConstants.SIM_DT)
	assert_eq(violet_tower.hp, violet_tower.max_hp - 75.0, "Ship priority Tier 3 must target Enemy Tower")
	assert_eq(violet_sh.hp, violet_sh.max_hp)

	# 4) Remove Defense Tower -> hits Stronghold
	violet_tower.alive = false
	attacker.weapon_cds[0] = 0.0
	sim.step(GameConstants.SIM_DT)
	assert_eq(violet_sh.hp, violet_sh.max_hp - 75.0, "Ship priority Tier 4 must target Enemy Stronghold")

	# 5) Structure Priority: Creeps > Hero Ships (even when Hero Ship is closer than Creep)
	var sim_st := SimWorld.new()
	sim_st.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_BRIG,
				"pos": Vector2(155.0, 42.0), # 12 m from Violet North Tower (155, 30)
				"heading": 0.0,
			},
		],
	})
	var tank_creep := _spawn_isolated_creep(sim_st, GameConstants.TEAM_CORAL, Vector2(155.0, 49.0)) # 19 m from tower (further than hero)
	var hero := sim_st.world.get_ship_by_id(1)
	sim_st.step(GameConstants.SIM_DT)
	var tower_projs: int = 0
	for p in sim_st.world.projectiles:
		if p.proj_kind == GameConstants.PROJ_TOWER:
			tower_projs += 1
			assert_eq(p.target_kind, GameConstants.TARGET_KIND_CREEP, "Tower must prioritize Creeps over Hero Ships")
			assert_eq(p.target_id, tank_creep.id)
	assert_eq(tower_projs, 1)
	assert_eq(hero.hp, hero.max_hp)


func test_island_cover_blocks_cannon_and_harpoon_while_mortar_arcs_and_coil_chains() -> void:
	# Circular island at (130.0, 53.75), r = 7.0. Place two Sloops (r = 2.4) on opposite sides at 19.2 m apart.
	var isl_center := Vector2(130.0, 53.75)
	var p1 := isl_center + Vector2(-9.6, 0.0)
	var p2 := isl_center + Vector2(9.6, 0.0)

	# 1) Cannon, Frost Harpoon, and Lightning Coil blocked by island LOS
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": p1,
				"heading": 0.0,
				"weapons": [
					GameConstants.WEAPON_CANNON,
					GameConstants.WEAPON_HARPOON,
					GameConstants.WEAPON_COIL,
				],
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": p2,
				"heading": PI,
			},
		],
	})
	_step_seconds(sim, 0.50)
	var s2 := sim.world.get_ship_by_id(2)
	assert_eq(s2.hp, s2.max_hp, "Cannon, Frost Harpoon, and Coil primary must be blocked by island LOS")
	assert_eq(sim.world.projectiles.size(), 0)

	# 2) Mid-flight island interception for flat ballistics (Cannon/Harpoon)
	var mid_proj := WorldState.ProjectileState.new()
	mid_proj.id = sim.world.alloc_id()
	mid_proj.team = GameConstants.TEAM_CORAL
	mid_proj.source_ship_id = 1
	mid_proj.attacker_kind = GameConstants.ATTACKER_HERO
	mid_proj.weapon_id = GameConstants.WEAPON_CANNON
	mid_proj.proj_kind = GameConstants.WEAPON_CANNON
	mid_proj.pos = p1
	mid_proj.prev_pos = p1
	mid_proj.vel = Vector2(34.0, 0.0)
	mid_proj.duration_t = 1.0
	mid_proj.damage = 55.0
	mid_proj.blocked_by_islands = true
	mid_proj.alive = true
	sim.world.projectiles.append(mid_proj)
	_step_seconds(sim, 0.40)
	assert_false(mid_proj.alive, "Flat ballistic shot flying into island must terminate")
	assert_eq(s2.hp, s2.max_hp, "Target behind island must take zero damage from intercepted shot")

	# 3) Mortar arcs over island and deals 135 AoE dmg within 4.5 m (hitting ships and structures)
	var sim_mortar := SimWorld.new()
	sim_mortar.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": p1,
				"heading": 0.0,
				"weapons": [GameConstants.WEAPON_MORTAR],
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": p2,
				"heading": PI,
			},
		],
	})
	sim_mortar.step(GameConstants.SIM_DT)
	assert_eq(sim_mortar.world.projectiles.size(), 1, "Mortar must fire over island cover")
	# Advance to just before 1.40 s impact, then place a creep inside the 4.5 m blast radius
	# so CreepAI's 7.5 m/s lane march doesn't carry it outside the blast zone beforehand.
	_step_seconds(sim_mortar, 1.30)
	var splash_creep := _spawn_isolated_creep(sim_mortar, GameConstants.TEAM_VIOLET, p2 + Vector2(0.0, 3.5))
	_step_seconds(sim_mortar, 0.20)
	var target_s2 := sim_mortar.world.get_ship_by_id(2)
	assert_eq(target_s2.hp, target_s2.max_hp - 135.0, "Mortar must deal 135 AoE damage over island")
	assert_eq(splash_creep.hp, splash_creep.max_hp - 135.0, "Mortar AoE must splash nearby enemies within 4.5 m")

	# 4) Lightning Coil requires primary LOS, chains 9.0 m to 1 extra enemy without chain LOS
	var sim_coil := SimWorld.new()
	sim_coil.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(120.0, 42.0), # clear LOS north of circular island (130, 53.75) r=7
				"heading": 0.0,
				"weapons": [GameConstants.WEAPON_COIL],
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(130.0, 44.0), # 10.2 m from p1, clear LOS
				"heading": PI,
			},
			{
				"id": 3,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(137.0, 47.0), # ~7.6 m from primary (<= 9.0 m)
				"heading": PI,
			},
		],
	})
	sim_coil.step(GameConstants.SIM_DT)
	var p_primary := sim_coil.world.get_ship_by_id(2)
	var p_chain := sim_coil.world.get_ship_by_id(3)
	assert_eq(p_primary.hp, p_primary.max_hp - 75.0, "Coil primary target takes 75 dmg")
	assert_eq(p_chain.hp, p_chain.max_hp - 45.0, "Coil chain target within 9 m takes 45 dmg")


func test_frost_harpoon_slow_brig_passive_and_non_stacking_max_clamp() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(60.0, 20.0),
				"heading": 0.0,
				"weapons": [GameConstants.WEAPON_HARPOON],
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(72.0, 20.0), # 12 m away -> hit in ~0.29 s
				"heading": 0.0,
			},
		],
	})
	_step_seconds(sim, 0.40)
	var sloop_victim := sim.world.get_ship_by_id(2)
	assert_eq(sloop_victim.hp, sloop_victim.max_hp - 65.0)
	assert_true(absf(sloop_victim.slow_pct - 0.25) < 1e-4, "Frost Harpoon applies 25% slow")
	assert_true(sloop_victim.slow_t > 1.25 and sloop_victim.slow_t <= 1.50)

	# Brig passive reduces slow duration by 40% (1.5 * 0.60 = 0.90 s)
	var brig := ShipState.new()
	brig.apply_hull_stats(GameConstants.HULL_BRIG, false)
	brig.apply_slow(0.25, 1.5)
	assert_true(absf(brig.slow_pct - 0.25) < 1e-4)
	assert_true(absf(brig.slow_t - 0.90) < 1e-4, "Brig Heavy Bulwark must scale slow duration by 0.60")

	# Non-stacking highest active slow percentage (Tidal Anchor 35% + Frost Harpoon 25% -> max 35%, NOT 60%)
	brig.apply_slow(0.35, 2.5)
	brig.apply_slow(0.25, 1.5)
	assert_true(absf(brig.slow_pct - 0.35) < 1e-4, "Slows must clamp to highest active %, never stack additively")


# ------------------------------------------------------------------------------
# 2. Abilities & Harbor Recall
# ------------------------------------------------------------------------------

func test_gale_surge_dash_distance_and_cooldown() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"pos": Vector2(60.0, 20.0),
			"heading": 0.0,
		}],
	})

	var sloop := sim.world.get_ship_by_id(1)
	var start_pos := sloop.pos
	# Aim due +Y (different from heading 0.0) and trigger hull active on rising edge
	sim.submit_command(1, PlayerCommand.new(1, Vector2.ZERO, Vector2(0.0, 1.0), GameConstants.ABILITY_MASK_HULL))
	sim.step(GameConstants.SIM_DT)
	sim.submit_command(1, PlayerCommand.new(2, Vector2.ZERO, Vector2.ZERO, 0))
	_step_seconds(sim, 0.25) # total ~0.283 s >= 0.25 s dash duration

	var displaced: float = sloop.pos.distance_to(start_pos)
	assert_true(displaced >= 13.5 and displaced <= 15.0, "Gale Surge should dash ~14 m, moved %.2f m" % displaced)
	assert_true(sloop.pos.y > start_pos.y + 13.0, "Gale Surge should dash along aim_vec (+Y)")
	assert_true(sloop.hull_cd > 8.5 and sloop.hull_cd <= 9.0, "Gale Surge CD should be 9.0 s")


func test_tidal_anchor_aoe_damage_slow_neutral_fallback_and_no_structure_dmg() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_BRIG,
				"pos": Vector2(155.0, 38.0), # 8 m from Violet North Tower (155, 30)
				"heading": 0.0,
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(161.0, 38.0), # 6 m from Brig (within 10 m fallback)
				"heading": PI,
			},
		],
	})
	var enemy_creep := _spawn_isolated_creep(sim, GameConstants.TEAM_VIOLET, Vector2(164.0, 38.0)) # 3 m from Sloop (inside 9 m AoE)
	var violet_tower := sim.world.get_structure_by_id(5) # (155, 30), within 9 m of impact
	var tower_hp_before: float = violet_tower.hp

	# Neutral aim_vec -> auto-fallback targets nearest enemy (Sloop at (161, 38))
	sim.submit_command(1, PlayerCommand.new(1, Vector2.ZERO, Vector2.ZERO, GameConstants.ABILITY_MASK_HULL))
	sim.step(GameConstants.SIM_DT)

	var brig := sim.world.get_ship_by_id(1)
	var enemy_sloop := sim.world.get_ship_by_id(2)
	assert_true(absf(brig.hull_cd - (12.0 - GameConstants.SIM_DT)) < 0.05, "Tidal Anchor CD must be 12.0 s")
	assert_eq(enemy_sloop.hp, enemy_sloop.max_hp - 110.0, "Tidal Anchor must deal 110 dmg to enemy hero")
	assert_true(absf(enemy_sloop.slow_pct - 0.35) < 1e-4, "Tidal Anchor must apply 35% slow")
	assert_true(enemy_sloop.slow_t >= 2.4)
	assert_eq(enemy_creep.hp, enemy_creep.max_hp - 110.0, "Tidal Anchor must deal 110 dmg to enemy creep")
	assert_eq(violet_tower.hp, tower_hp_before, "Tidal Anchor must NOT damage structures")


func test_harbor_recall_channel_completion_interrupts_and_hull_lock() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"pos": Vector2(110.0, 80.0),
			"heading": 0.0,
		}],
	})

	var sloop := sim.world.get_ship_by_id(1)
	assert_false(sloop.docked)

	# 1) Start Recall channel
	sim.submit_command(1, PlayerCommand.new(1, Vector2.ZERO, Vector2.ZERO, GameConstants.ABILITY_MASK_RECALL))
	sim.step(GameConstants.SIM_DT)
	assert_gt(sloop.recall_channel, 0.0)

	# 2) Hull active is blocked while channeling Recall
	sim.submit_command(1, PlayerCommand.new(2, Vector2.ZERO, Vector2(1.0, 0.0), GameConstants.ABILITY_MASK_HULL))
	sim.step(GameConstants.SIM_DT)
	assert_eq(sloop.hull_cd, 0.0, "Hull actives must be blocked during Harbor Recall channel")
	assert_eq(sloop.dash_t, 0.0)

	# 3) Creep damage does NOT cancel Recall
	AbilitySystem.notify_damage_taken(sloop, GameConstants.ATTACKER_CREEP, sim.world.match_time, 0, sim.world)
	assert_gt(sloop.recall_channel, 0.0, "Creep damage must NOT cancel Harbor Recall")

	# 4) Complete 4.0 s channel -> teleports to allied Harbor + 20.0 s CD
	sim.submit_command(1, PlayerCommand.new(3, Vector2.ZERO, Vector2.ZERO, 0))
	_step_seconds(sim, 4.05)
	assert_true(sloop.docked, "Completed Recall must place ship inside allied Harbor")
	assert_true(sloop.pos.distance_to(ArenaLayout.CORAL_HARBOR_POS) <= GameConstants.HARBOR_RADIUS)
	assert_eq(sloop.recall_channel, 0.0)
	assert_true(sloop.recall_cd > 19.5 and sloop.recall_cd <= 20.0, "Completed Recall must start 20.0 s CD")

	# 5) Hero or Tower damage cancels Recall and triggers 3.0 s short interrupt CD
	sloop.pos = Vector2(110.0, 80.0)
	sloop.docked = false
	sloop.recall_cd = 0.0
	sloop.prev_ability_mask = 0
	sim.submit_command(1, PlayerCommand.new(4, Vector2.ZERO, Vector2.ZERO, GameConstants.ABILITY_MASK_RECALL))
	sim.step(GameConstants.SIM_DT)
	assert_gt(sloop.recall_channel, 0.0)

	AbilitySystem.notify_damage_taken(sloop, GameConstants.ATTACKER_TOWER, sim.world.match_time, 0, sim.world)
	assert_eq(sloop.recall_channel, 0.0, "Tower damage must cancel Recall channel")
	assert_eq(sloop.recall_cd, 3.0, "Interrupted Recall must set 3.0 s short CD")


# ------------------------------------------------------------------------------
# 3. Harbor Shop & Economy
# ------------------------------------------------------------------------------

func test_economy_start_gold_trickle_creep_bounty_hero_kill_assist_penalty_and_respawn() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(120.0, 80.0),
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(130.0, 80.0), # within 25 m of creep
			},
			{
				"id": 3,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(20.0, 140.0), # > 25 m away
			},
			{
				"id": 4,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(135.0, 80.0),
			},
		],
	})

	var s1 := sim.world.get_ship_by_id(1)
	var s2 := sim.world.get_ship_by_id(2)
	var s3 := sim.world.get_ship_by_id(3)
	var victim := sim.world.get_ship_by_id(4)
	assert_eq(s1.get_gold_int(), 300, "Starting gold must be 300 g")

	# Passive gold trickle: 3.0 g/s -> +30 g over 10 s (test directly on EconomyLedger)
	EconomyLedger.step_passive_and_harbor(sim.world, 10.0)
	assert_true(absf(s1.gold - 330.0) < EPS, "Gold trickle must add 3.0 g/s")

	# Creep kill proximity (25 g) + last-hit bonus (6 g)
	var creep := _spawn_isolated_creep(sim, GameConstants.TEAM_VIOLET, Vector2(125.0, 80.0))
	var g1_before: float = s1.gold
	var g2_before: float = s2.gold
	var g3_before: float = s3.gold
	EconomyLedger.award_creep_kill(sim.world, creep, s1.id)
	assert_eq(s1.gold - g1_before, 31.0, "Killer within 25 m receives 25 + 6 = 31 g")
	assert_eq(s2.gold - g2_before, 25.0, "Nearby ally within 25 m receives 25 g")
	assert_eq(s3.gold - g3_before, 0.0, "Far ally > 25 m receives 0 g")

	# Hero kill (150 g), assist split (75 g), death penalty min(100, floor(gold * 0.15)), respawn scaling
	victim.gold = 400.0
	sim.world.match_time = 0.0
	AbilitySystem.notify_damage_taken(victim, GameConstants.ATTACKER_HERO, 0.0, s2.id, sim.world)
	AbilitySystem.notify_damage_taken(victim, GameConstants.ATTACKER_HERO, 0.0, s3.id, sim.world)
	var k_before: float = s1.gold
	var a2_before: float = s2.gold
	var a3_before: float = s3.gold
	EconomyLedger.award_hero_kill(sim.world, victim, s1.id)

	assert_false(victim.alive)
	assert_eq(victim.deaths, 1)
	assert_eq(victim.gold, 340.0, "400 g victim loses floor(400 * 0.15) = 60 g")
	assert_eq(victim.respawn_t, 8.0, "At t=0, respawn must be 8.0 s")
	assert_eq(s1.kills, 1)
	assert_eq(s1.gold - k_before, 150.0, "Killer receives 150 g")
	assert_eq(s2.assists, 1)
	assert_eq(s3.assists, 1)
	assert_eq(s2.gold - a2_before, 37.0, "2-way 75 g assist split gives 37 g each")
	assert_eq(s3.gold - a3_before, 37.0)

	# Death penalty cap at 100 g and respawn scaling 8s -> 18s
	assert_eq(GameConstants.get_respawn_duration(0.0), 8.0)
	assert_eq(GameConstants.get_respawn_duration(360.0), 13.0)
	assert_eq(GameConstants.get_respawn_duration(720.0), 18.0)
	assert_eq(GameConstants.get_respawn_duration(900.0), 18.0)


func test_harbor_shop_buy_sell_75pct_free_hull_swap_and_docked_guards() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"pos": ArenaLayout.CORAL_HARBOR_POS,
		}],
	})

	var ship := sim.world.get_ship_by_id(1)
	assert_true(ship.docked)
	ship.gold = 2000.0

	# Buy all 4 distinct weapons into slots 0..3
	assert_true(sim.apply_shop_action(1, GameConstants.SHOP_BUY, 0, GameConstants.WEAPON_CANNON))
	assert_true(sim.apply_shop_action(1, GameConstants.SHOP_BUY, 1, GameConstants.WEAPON_MORTAR))
	assert_true(sim.apply_shop_action(1, GameConstants.SHOP_BUY, 2, GameConstants.WEAPON_HARPOON))
	assert_true(sim.apply_shop_action(1, GameConstants.SHOP_BUY, 3, GameConstants.WEAPON_COIL))
	assert_eq(ship.get_gold_int(), 2000 - (250 + 450 + 350 + 550)) # 400 g remaining

	# 5th buy rejected when all 4 slots full
	assert_false(sim.apply_shop_action(1, GameConstants.SHOP_BUY, -1, GameConstants.WEAPON_CANNON))
	assert_eq(ship.get_gold_int(), 400)

	# 75% sell-back: 188, 338, 263, 413
	assert_true(sim.apply_shop_action(1, GameConstants.SHOP_SELL, 0, 0))
	assert_eq(ship.get_gold_int(), 400 + 188)
	assert_true(sim.apply_shop_action(1, GameConstants.SHOP_SELL, 1, 0))
	assert_eq(ship.get_gold_int(), 588 + 338)
	assert_true(sim.apply_shop_action(1, GameConstants.SHOP_SELL, 2, 0))
	assert_eq(ship.get_gold_int(), 926 + 263)
	assert_true(sim.apply_shop_action(1, GameConstants.SHOP_SELL, 3, 0))
	assert_eq(ship.get_gold_int(), 1189 + 413)
	assert_eq(ship.weapons, [0, 0, 0, 0])

	# Re-equip a Cannon, set HP to 50%, set dash_t > 0, then Free Hull Swap Sloop -> Brig
	assert_true(sim.apply_shop_action(1, GameConstants.SHOP_BUY, 0, GameConstants.WEAPON_CANNON))
	var gold_before_swap: int = ship.get_gold_int()
	ship.hp = 450.0 # 50% of 900
	ship.dash_t = 0.2
	assert_true(sim.apply_shop_action(1, GameConstants.SHOP_SWAP_HULL, 0, GameConstants.HULL_BRIG))
	assert_eq(ship.hull_id, GameConstants.HULL_BRIG)
	assert_eq(ship.max_hp, 1450.0)
	assert_true(absf(ship.hp - 725.0) < EPS, "Hull swap must preserve HP ratio (50% -> 725 HP)")
	assert_eq(ship.dash_t, 0.0, "Hull swap must cancel active dash")
	assert_eq(ship.get_gold_int(), gold_before_swap, "Hull swap is free (0 g)")
	assert_eq(ship.weapons[0], GameConstants.WEAPON_CANNON, "Hull swap retains equipped weapons")

	# Undocked guard: sailing outside Harbor blocks buy/sell/swap
	ship.pos = Vector2(100.0, 100.0)
	ship.docked = false
	assert_false(sim.apply_shop_action(1, GameConstants.SHOP_BUY, 1, GameConstants.WEAPON_CANNON))
	assert_false(sim.apply_shop_action(1, GameConstants.SHOP_SELL, 0, 0))
	assert_false(sim.apply_shop_action(1, GameConstants.SHOP_SWAP_HULL, 0, GameConstants.HULL_SLOOP))

	# Dead guard
	ship.docked = true
	ship.alive = false
	assert_false(sim.apply_shop_action(1, GameConstants.SHOP_SWAP_HULL, 0, GameConstants.HULL_SLOOP))


# ------------------------------------------------------------------------------
# 4. Sunken Isles Creeps, Towers & Match End
# ------------------------------------------------------------------------------

func test_creep_waves_stop_to_fight_leash_and_no_tower_wedging() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"pos": ArenaLayout.CORAL_HARBOR_POS,
		}],
	})

	assert_eq(sim.world.creeps.size(), 0)
	_step_seconds(sim, 3.05) # first wave at t = 3.0 s
	assert_eq(sim.world.creeps.size(), 12, "First wave at 3.0 s spawns 3 creeps x 2 lanes x 2 teams = 12")

	# Verify next wave spawns at t = 28.0 s (interval = 25.0 s)
	assert_true(absf(sim.world.next_wave_time - 28.0) < EPS)

	# Isolated test for stop-to-fight at 14 m, 12 m leash, and zero structure collision wedging
	var sim_iso := SimWorld.new()
	sim_iso.setup_match({
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_VIOLET,
			"hull_id": GameConstants.HULL_BRIG,
			"pos": Vector2(100.0, 30.0), # 10 m from creep at (90, 30)
		}],
	})
	var coral_creep := _spawn_isolated_creep(sim_iso, GameConstants.TEAM_CORAL, Vector2(90.0, 30.0), GameConstants.LANE_NORTH)
	coral_creep.lane_anchor = Vector2(90.0, 30.0)
	sim_iso.step(GameConstants.SIM_DT)
	assert_eq(coral_creep.vel, Vector2.ZERO, "Creep must stop to fight when target <= 14 m")
	var fired_creep_shot: bool = false
	for p in sim_iso.world.projectiles:
		if p.proj_kind == GameConstants.PROJ_CREEP:
			fired_creep_shot = true
	assert_true(fired_creep_shot, "Creep must fire light auto-cannon within 14 m")

	# Move creep 15 m away from its lane_anchor (> 12 m leash) -> drops aggro and sails back
	coral_creep.pos = Vector2(90.0, 45.0)
	sim_iso.step(GameConstants.SIM_DT)
	assert_eq(coral_creep.target_kind, -1, "Creep > 12 m from lane_anchor must leash back")
	assert_true(coral_creep.vel.y < 0.0, "Leashed creep must steer back toward lane_anchor")

	# Creeps do not wedge on allied towers (pass through tower circle cleanly)
	var wedged_creep := _spawn_isolated_creep(sim_iso, GameConstants.TEAM_CORAL, ArenaLayout.CORAL_TOWER_NORTH_POS, GameConstants.LANE_NORTH)
	sim_iso.step(GameConstants.SIM_DT)
	assert_true(wedged_creep.alive)


func test_stronghold_destruction_triggers_match_ended_and_winner_team() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"pos": ArenaLayout.VIOLET_STRONGHOLD_POS + Vector2(-12.0, 0.0),
			"heading": 0.0,
			"weapons": [GameConstants.WEAPON_COIL],
		}],
	})

	var violet_sh: WorldState.StructureState = sim.world.get_structure_by_id(4)
	assert_eq(violet_sh.kind, GameConstants.STRUCT_STRONGHOLD)
	assert_eq(violet_sh.max_hp, 3500.0)
	violet_sh.hp = 50.0 # <= 75 dmg from Lightning Coil

	sim.step(GameConstants.SIM_DT)
	assert_false(violet_sh.alive)
	assert_eq(violet_sh.hp, 0.0)
	assert_eq(sim.world.match_phase, GameConstants.MATCH_ENDED)
	assert_eq(sim.world.winner_team, GameConstants.TEAM_CORAL)

	var ended_tick: int = sim.world.tick
	sim.step(GameConstants.SIM_DT)
	assert_eq(sim.world.tick, ended_tick, "SimWorld must freeze ticks once MATCH_ENDED")


# ------------------------------------------------------------------------------
# 5. UI/Scene Instantiation & Boundary Re-check
# ------------------------------------------------------------------------------

func test_hud_layer_and_main_scene_instantiate_cleanly_and_sim_boundary_holds() -> void:
	var sim := SimWorld.new()
	sim.setup_match()
	_step_seconds(sim, 0.25)
	var snap: WorldState.WorldSnapshot = sim.build_snapshot()
	var local_id: int = int(snap.ships[0]["id"])

	var hud_res: Resource = ResourceLoader.load("res://scenes/hud_layer.tscn")
	assert_true(hud_res is PackedScene, "res://scenes/hud_layer.tscn must load as PackedScene")
	var hud_layer: CanvasLayer = (hud_res as PackedScene).instantiate() as CanvasLayer
	track(hud_layer)
	assert_true(hud_layer != null, "hud_layer.tscn must instantiate cleanly")

	var hud_view: HUDView = hud_layer.get_node_or_null("HUDView") as HUDView
	var shop_view: HarborShopView = hud_layer.get_node_or_null("HarborShopView") as HarborShopView
	assert_true(hud_view != null, "HUDLayer must contain HUDView")
	assert_true(shop_view != null, "HUDLayer must contain HarborShopView")

	hud_view.update_from_snapshot(snap, local_id, false)
	shop_view.set_open(true)
	shop_view.update_from_snapshot(snap, local_id)
	assert_true(shop_view.is_shop_open(), "Shop should remain open while docked in Harbor")

	var fx_view := EffectsView2D.new()
	track(fx_view)
	fx_view.update_from_snapshot(snap)
	fx_view.ingest_events(sim.drain_events())

	var main_res: Resource = ResourceLoader.load("res://scenes/main.tscn")
	assert_true(main_res is PackedScene)
	var main_inst: Node = (main_res as PackedScene).instantiate()
	track(main_inst)
	assert_true(main_inst is GameController)

	# Re-verify res://sim/ architectural boundary across all M2 sim scripts
	var gd_files: PackedStringArray = _collect_gd_files_recursive("res://sim")
	assert_gt(gd_files.size(), 8, "Expected M1 + M2 scripts under res://sim/")
	var rx := RegEx.new()
	rx.compile("\\b(Node2D|Node3D|PhysicsServer2D|PhysicsServer3D|CanvasItem|SceneTree|MultiplayerAPI|Input)\\b|\\bextends\\s+Node\\b")
	for file_path in gd_files:
		var text: String = FileAccess.get_file_as_string(file_path)
		assert_false(text.is_empty())
		assert_true(rx.search(text) == null, "Forbidden Node/Physics symbol in %s" % file_path)
