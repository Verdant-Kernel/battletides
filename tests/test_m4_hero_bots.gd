@tool
class_name TestM4HeroBots
extends McpTestSuite
## Milestone 4 black-box acceptance & regression suite for Hero Bots:
## 2v2 / 3v3 slot-filling, lane assignment, FSM transitions (RETREAT, Recall, HARBOR_DOCKED,
## preset shop buys, SKIRMISH, solo tower safety), full bot match validation, and sim boundary check.


func suite_name() -> String:
	return "m4_hero_bots"


# ------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------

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


func _step_seconds(sim: SimWorld, seconds: float) -> void:
	var ticks: int = roundi(seconds / GameConstants.SIM_DT)
	for _i in range(ticks):
		sim.step(GameConstants.SIM_DT)


# ------------------------------------------------------------------------------
# 1. Slot-Filling 2v2 & 3v3 + Alternating Lanes
# ------------------------------------------------------------------------------

func test_sim_world_slot_filling_2v2_and_3v3_and_alternating_lanes() -> void:
	# 2v2 with 1 human -> 4 ships (1 human + 3 bots, 2 Coral / 2 Violet)
	var sim_2v2 := SimWorld.new()
	sim_2v2.setup_match({
		"match_size": 2,
		"fill_bots": true,
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"is_bot": false,
		}],
	})
	assert_eq(sim_2v2.world.ships.size(), 4, "2v2 match must spawn 4 ships")

	var coral_count: int = 0
	var violet_count: int = 0
	var bot_count: int = 0
	for s in sim_2v2.world.ships:
		if s.team == GameConstants.TEAM_CORAL:
			coral_count += 1
		elif s.team == GameConstants.TEAM_VIOLET:
			violet_count += 1
		if s.is_bot:
			bot_count += 1
			sim_2v2.bot_ai.compute_command(s, sim_2v2.world, sim_2v2.spatial, GameConstants.SIM_DT)
			assert_eq(sim_2v2.bot_ai.get_bot_lane(s.id), posmod(s.slot_idx, 2))
	assert_eq(coral_count, 2)
	assert_eq(violet_count, 2)
	assert_eq(bot_count, 3)

	# 3v3 with 1 human -> 6 ships (1 human + 5 bots, 3 Coral / 3 Violet)
	var sim_3v3 := SimWorld.new()
	sim_3v3.setup_match({
		"match_size": 3,
		"fill_bots": true,
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"is_bot": false,
		}],
	})
	assert_eq(sim_3v3.world.ships.size(), 6, "3v3 match must spawn 6 ships")

	var c3: int = 0
	var v3: int = 0
	var b3: int = 0
	for s in sim_3v3.world.ships:
		if s.team == GameConstants.TEAM_CORAL:
			c3 += 1
		elif s.team == GameConstants.TEAM_VIOLET:
			v3 += 1
		if s.is_bot:
			b3 += 1
			sim_3v3.bot_ai.compute_command(s, sim_3v3.world, sim_3v3.spatial, GameConstants.SIM_DT)
			assert_eq(sim_3v3.bot_ai.get_bot_lane(s.id), posmod(s.slot_idx, 2))
	assert_eq(c3, 3)
	assert_eq(v3, 3)
	assert_eq(b3, 5)


# ------------------------------------------------------------------------------
# 2. Hero Bot FSM: RETREAT, Recall, HARBOR_DOCKED, Heal & Preset Buys
# ------------------------------------------------------------------------------

func test_hero_bot_retreat_recall_harbor_heal_and_preset_buys() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"match_size": 1,
		"fill_bots": false,
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"is_bot": true,
				"pos": Vector2(120.0, 30.0), # > 26 m from all enemies/structures
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_BRIG,
				"is_bot": true,
				"pos": ArenaLayout.VIOLET_HARBOR_POS,
			},
		],
	})

	var sloop_bot := sim.world.get_ship_by_id(1)
	var brig_bot := sim.world.get_ship_by_id(2)
	sloop_bot.hp = 200.0 # 22.2% < 30% RETREAT threshold
	sloop_bot.last_damaged_by_hero_or_struct_t = -10.0

	# Step 1 tick -> RETREAT state + triggers Harbor Recall
	sim.step(GameConstants.SIM_DT)
	assert_eq(sim.bot_ai.get_bot_state(1), HeroBotAI.BotState.RETREAT)
	assert_gt(sloop_bot.recall_channel, 0.0, "Safe retreating bot > 26 m from threats should channel Harbor Recall")

	# Step 4.1 s -> Recall completes -> docked in Coral Harbor -> HARBOR_DOCKED -> buys affordable weapon -> heals >= 85% -> LANING
	_step_seconds(sim, 4.10)
	assert_true(sloop_bot.docked, "Recall completion must dock bot in allied Harbor")
	assert_ne(sloop_bot.weapons[0], GameConstants.WEAPON_NONE, "Docked bot must execute affordable preset buy")

	# Step until healed >= 85% HP and verify return to LANING
	_step_seconds(sim, 5.0)
	assert_true(sloop_bot.hp >= sloop_bot.max_hp * 0.85)
	assert_eq(sim.bot_ai.get_bot_state(1), HeroBotAI.BotState.LANING)

	# Verify exact Sloop and Brig preset buy sequences when gold is plentiful
	sloop_bot.pos = ArenaLayout.CORAL_HARBOR_POS
	sloop_bot.docked = true
	sloop_bot.weapons = [0, 0, 0, 0]
	sloop_bot.gold = 3000.0
	var sloop_actions: Array[Dictionary] = sim.bot_ai.try_harbor_shop(sloop_bot)
	assert_eq(sloop_actions.size(), 4)
	assert_eq(
		sloop_bot.weapons,
		[GameConstants.WEAPON_CANNON, GameConstants.WEAPON_HARPOON, GameConstants.WEAPON_COIL, GameConstants.WEAPON_MORTAR]
	)

	brig_bot.pos = ArenaLayout.VIOLET_HARBOR_POS
	brig_bot.docked = true
	brig_bot.weapons = [0, 0, 0, 0]
	brig_bot.gold = 3000.0
	var brig_actions: Array[Dictionary] = sim.bot_ai.try_harbor_shop(brig_bot)
	assert_eq(brig_actions.size(), 4)
	assert_eq(
		brig_bot.weapons,
		[GameConstants.WEAPON_CANNON, GameConstants.WEAPON_MORTAR, GameConstants.WEAPON_CANNON, GameConstants.WEAPON_COIL]
	)


# ------------------------------------------------------------------------------
# 3. Hero Bot FSM: SKIRMISH Engagement & Solo Tower-Dive Safety
# ------------------------------------------------------------------------------

func test_hero_bot_skirmish_engagement_and_solo_tower_safety() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"match_size": 1,
		"fill_bots": false,
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"is_bot": true,
				"pos": Vector2(118.0, 30.0), # open water in North Lane, > 24 m from towers
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_BRIG,
				"is_bot": true,
				"pos": Vector2(133.0, 30.0), # 15 m away (< 28 m SKIRMISH range)
			},
		],
	})

	sim.step(GameConstants.SIM_DT)
	assert_eq(sim.bot_ai.get_bot_state(1), HeroBotAI.BotState.SKIRMISH)
	assert_eq(sim.bot_ai.get_bot_state(2), HeroBotAI.BotState.SKIRMISH)

	# Solo tower-dive safety: place Coral bot inside untanked Violet North Tower (155, 30) range (23 m)
	# with no allied creeps -> bot must steer away from tower and NOT enter SKIRMISH under untanked tower.
	var coral_bot := sim.world.get_ship_by_id(1)
	var violet_bot := sim.world.get_ship_by_id(2)
	coral_bot.pos = Vector2(155.0, 52.0) # 22 m from Violet North Tower (155, 30)
	violet_bot.pos = Vector2(155.0, 36.0) # enemy hero inside enemy tower
	var cmd: PlayerCommand = sim.bot_ai.compute_command(coral_bot, sim.world, sim.spatial, GameConstants.SIM_DT)
	assert_eq(sim.bot_ai.get_bot_state(1), HeroBotAI.BotState.LANING, "Bot must not skirmish inside untanked enemy tower")
	assert_gt(cmd.steer_vec.y, 0.3, "Bot inside untanked enemy tower must back away (+Y)")


# ------------------------------------------------------------------------------
# 4. Full Headless 2v2 Bot Match Simulation (bounded <= 27000 ticks)
# ------------------------------------------------------------------------------

func test_full_2v2_bot_match_simulation_bounded_27000_ticks() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"match_size": 2,
		"fill_bots": true,
		"players": [],
	})
	assert_eq(sim.world.ships.size(), 4)

	var max_ticks: int = 27000
	for _tick_idx in range(max_ticks):
		sim.step(GameConstants.SIM_DT)
		if sim.world.match_phase == GameConstants.MATCH_ENDED:
			break

	# Verify zero NaN / out-of-bounds positions and active bot progression across the match
	var any_bot_bought_weapon: bool = false
	for s in sim.world.ships:
		assert_false(is_nan(s.pos.x) or is_nan(s.pos.y), "Bot position must never be NaN")
		assert_false(is_nan(s.vel.x) or is_nan(s.vel.y), "Bot velocity must never be NaN")
		assert_true(s.pos.x >= 0.0 and s.pos.x <= GameConstants.ARENA_WIDTH)
		assert_true(s.pos.y >= 0.0 and s.pos.y <= GameConstants.ARENA_HEIGHT)
		for wid in s.weapons:
			if wid != GameConstants.WEAPON_NONE:
				any_bot_bought_weapon = true
	assert_true(any_bot_bought_weapon, "Bots must buy weapons during the match")

	var any_structure_damaged: bool = false
	for st in sim.world.structures:
		if st.hp < st.max_hp:
			any_structure_damaged = true
			break

	if sim.world.match_phase == GameConstants.MATCH_ENDED:
		assert_true(sim.world.winner_team == GameConstants.TEAM_CORAL or sim.world.winner_team == GameConstants.TEAM_VIOLET)
	else:
		# Symmetric 2v2 can be closely matched; assert structure siege progress and also validate
		# deterministic Stronghold 0 HP match completion in an asymmetric 3v1 bot match.
		assert_true(any_structure_damaged, "Bots must push lanes and damage enemy structures")

		var sim_asym := SimWorld.new()
		sim_asym.setup_match({
			"match_size": 3,
			"fill_bots": false,
			"players": [
				{"id": 1, "team": GameConstants.TEAM_CORAL, "hull_id": GameConstants.HULL_SLOOP, "slot_idx": 0, "is_bot": true},
				{"id": 2, "team": GameConstants.TEAM_CORAL, "hull_id": GameConstants.HULL_BRIG, "slot_idx": 1, "is_bot": true},
				{"id": 3, "team": GameConstants.TEAM_CORAL, "hull_id": GameConstants.HULL_SLOOP, "slot_idx": 2, "is_bot": true},
				{"id": 4, "team": GameConstants.TEAM_VIOLET, "hull_id": GameConstants.HULL_SLOOP, "slot_idx": 0, "is_bot": true},
			],
		})
		for _t in range(12000):
			sim_asym.step(GameConstants.SIM_DT)
			if sim_asym.world.match_phase == GameConstants.MATCH_ENDED:
				break
		assert_eq(sim_asym.world.match_phase, GameConstants.MATCH_ENDED, "3v1 bot match must reach Stronghold destruction")
		assert_eq(sim_asym.world.winner_team, GameConstants.TEAM_CORAL)


# ------------------------------------------------------------------------------
# 5. Final Architectural Boundary Re-check (including HeroBotAI)
# ------------------------------------------------------------------------------

func test_sim_boundary_holds_with_hero_bot_ai() -> void:
	var gd_files: PackedStringArray = _collect_gd_files_recursive("res://sim")
	assert_true(gd_files.has("res://sim/ai/hero_bot_ai.gd"), "Expected res://sim/ai/hero_bot_ai.gd")

	var rx := RegEx.new()
	rx.compile("\\b(Node2D|Node3D|PhysicsServer2D|PhysicsServer3D|CanvasItem|SceneTree|MultiplayerAPI|Input)\\b|\\bextends\\s+Node\\b")
	for file_path in gd_files:
		var text: String = FileAccess.get_file_as_string(file_path)
		assert_false(text.is_empty(), "Failed to read %s" % file_path)
		assert_true(rx.search(text) == null, "Forbidden Node/Physics symbol in %s" % file_path)
