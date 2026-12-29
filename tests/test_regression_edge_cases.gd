@tool
class_name TestRegressionEdgeCases
extends McpTestSuite
## Adversarial Gate 2 regression & edge-case suite for BATTLETIDES v0.1.
## Covers codec overflow clamping, economy 25 m boundary, Tidal Anchor 9 m boundary,
## Harbor Recall slot saturation, CreepAI leash boundary, Lightning Coil (-1, -1) VFX,
## simultaneous Stronghold destruction, HarborShopView D-Pad & GUI focus, and ENet rematch/late-join.

const REGRESSION_PORT: int = 17788
const EPS := 0.01

var _sessions: Array[NetSession] = []


func suite_name() -> String:
	return "regression_edge_cases"


func teardown() -> void:
	for s in _sessions:
		if is_instance_valid(s):
			s.disconnect_session()
			s.free()
	_sessions.clear()


func _make_session() -> NetSession:
	var s := NetSession.new()
	_sessions.append(s)
	return s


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
# 1. SnapshotCodec Boundary & Overflow Clamping
# ------------------------------------------------------------------------------

func test_snapshot_codec_clamps_extreme_values_without_wraparound() -> void:
	var snap := WorldState.TeamSnapshot.new()
	snap.team_id = GameConstants.TEAM_CORAL
	snap.tick = 100
	snap.match_time = 7000.0 # > 6553.5 s u16 decisecond limit
	snap.match_phase = GameConstants.MATCH_PLAYING
	snap.winner_team = GameConstants.TEAM_NONE
	snap.ships.append({
		"id": 1,
		"team": GameConstants.TEAM_CORAL,
		"hull_id": GameConstants.HULL_BRIG,
		"is_bot": false,
		"pos": Vector2(260.0, 160.0),
		"vel": Vector2(400.0, -400.0), # exceeds s16 * 100 range
		"heading": PI,
		"hp": 70000.0, # exceeds u16
		"max_hp": 1450.0,
		"alive": true,
		"respawn_t": 0.0,
		"docked": true,
		"gold": 70000, # exceeds u16 (65535)
		"kills": 300,
		"deaths": 0,
		"assists": 0,
		"weapons": [1, 2, 3, 4],
		"hull_cd": 30.0,
		"recall_cd": 30.0,
		"recall_channel": 0.0,
		"slow_pct": 0.0,
		"slow_t": 0.0,
	})
	snap.creeps.append({
		"id": 101,
		"team": GameConstants.TEAM_VIOLET,
		"lane": GameConstants.LANE_NORTH,
		"pos": Vector2(130.0, 80.0),
		"heading": 0.0,
		"hp": 300.0, # exceeds u8 (255)
		"max_hp": 300.0,
	})

	var bytes: PackedByteArray = SnapshotCodec.encode_snapshot(snap)
	var decoded: WorldState.TeamSnapshot = SnapshotCodec.decode_snapshot(bytes, GameConstants.TEAM_CORAL)
	assert_eq(decoded.ships.size(), 1)
	assert_eq(decoded.creeps.size(), 1)
	assert_eq(int(decoded.ships[0]["gold"]), 65535, "Gold > 65535 must clamp to 65535 without wrapping")
	assert_eq(roundi(float(decoded.ships[0]["hp"])), 65535, "Ship HP > 65535 must clamp to 65535")
	assert_eq(roundi(float(decoded.creeps[0]["hp"])), 255, "Creep HP > 255 must clamp to 255 without wrapping")
	assert_true(absf((decoded.ships[0]["vel"] as Vector2).x - 327.67) < 0.02, "Vel X must clamp cleanly")
	assert_true(absf((decoded.ships[0]["vel"] as Vector2).y + 327.67) < 0.02, "Negative Vel Y must clamp cleanly")


# ------------------------------------------------------------------------------
# 2. Economy 25 m Boundary & Tidal Anchor 9 m Boundary
# ------------------------------------------------------------------------------

func test_economy_creep_last_hit_beyond_25m_vs_within_25m_no_double_credit() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [
			{"id": 1, "team": GameConstants.TEAM_CORAL, "hull_id": GameConstants.HULL_SLOOP, "pos": Vector2(100.0, 80.0)},
			{"id": 2, "team": GameConstants.TEAM_CORAL, "hull_id": GameConstants.HULL_SLOOP, "pos": Vector2(125.0, 80.0)}, # exact 25.0 m from (100,80)
			{"id": 3, "team": GameConstants.TEAM_CORAL, "hull_id": GameConstants.HULL_SLOOP, "pos": Vector2(125.1, 80.0)}, # > 25.0 m
		],
	})
	var s1 := sim.world.get_ship_by_id(1)
	var s2 := sim.world.get_ship_by_id(2)
	var s3 := sim.world.get_ship_by_id(3)

	# Case A: Killer (s1) within 25 m, s2 at exact 25.0 m, s3 at 25.1 m
	var c1 := _spawn_isolated_creep(sim, GameConstants.TEAM_VIOLET, Vector2(100.0, 80.0))
	var g1_a: float = s1.gold
	var g2_a: float = s2.gold
	var g3_a: float = s3.gold
	EconomyLedger.award_creep_kill(sim.world, c1, s1.id)
	assert_eq(s1.gold - g1_a, 31.0, "Killer <= 25 m gets 25 + 6 = 31 g (no double credit)")
	assert_eq(s2.gold - g2_a, 25.0, "Ally at exact 25.0 m gets 25 g")
	assert_eq(s3.gold - g3_a, 0.0, "Ally at 25.1 m gets 0 g")

	# Case B: Killer (s3) > 25 m away (e.g. Mortar snipe at 38 m)
	s3.pos = Vector2(138.0, 80.0)
	var c2 := _spawn_isolated_creep(sim, GameConstants.TEAM_VIOLET, Vector2(100.0, 80.0))
	var g1_b: float = s1.gold
	var g3_b: float = s3.gold
	EconomyLedger.award_creep_kill(sim.world, c2, s3.id)
	assert_eq(s1.gold - g1_b, 25.0, "Ally <= 25 m gets 25 g proximity")
	assert_eq(s3.gold - g3_b, 31.0, "Long-range killer > 25 m gets 25 + 6 = 31 g")


func test_tidal_anchor_exact_9m_boundary_and_creep_vs_ship() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [
			{"id": 1, "team": GameConstants.TEAM_CORAL, "hull_id": GameConstants.HULL_BRIG, "pos": Vector2(100.0, 80.0)},
			{"id": 2, "team": GameConstants.TEAM_VIOLET, "hull_id": GameConstants.HULL_SLOOP, "pos": Vector2(109.0, 80.0)}, # exact 9.0 m
			{"id": 3, "team": GameConstants.TEAM_VIOLET, "hull_id": GameConstants.HULL_SLOOP, "pos": Vector2(109.05, 80.0)}, # outside 9.0 m
		],
	})
	var creep_in := _spawn_isolated_creep(sim, GameConstants.TEAM_VIOLET, Vector2(100.0, 89.0)) # exact 9.0 m
	var creep_out := _spawn_isolated_creep(sim, GameConstants.TEAM_VIOLET, Vector2(100.0, 89.05)) # outside 9.0 m

	# Aim with tiny deadzone-filtered vector -> since enemies are at 9.0 m, use explicit aim_vec (0,0) with enemy at 9.0 m?
	# _resolve_tidal_anchor_target picks nearest enemy within 10 m, so aim directly at (100, 80) by placing dummy?
	# Better: pass aim_vec = Vector2(0.01, 0) < AIM_DEADZONE (no), wait: nearest enemy IS at 9.0 m, which shifts impact_pos!
	# To cast centered at (100, 80), place an enemy creep at (100, 80) or aim_vec = Vector2.ZERO with no enemies <= 10 m?
	# Actually, spawn an enemy creep at (100, 80) so fallback targets (100, 80)!
	var center_creep := _spawn_isolated_creep(sim, GameConstants.TEAM_VIOLET, Vector2(100.0, 80.0))
	sim.submit_command(1, PlayerCommand.new(1, Vector2.ZERO, Vector2.ZERO, GameConstants.ABILITY_MASK_HULL))
	sim.step(GameConstants.SIM_DT)

	var s2 := sim.world.get_ship_by_id(2)
	var s3 := sim.world.get_ship_by_id(3)
	assert_eq(center_creep.hp, center_creep.max_hp - 110.0)
	assert_eq(s2.hp, s2.max_hp - 110.0, "Ship at exact 9.0 m boundary must be hit")
	assert_eq(s3.hp, s3.max_hp, "Ship at 9.05 m must NOT be hit")
	assert_eq(creep_in.hp, creep_in.max_hp - 110.0, "Creep at exact 9.0 m boundary must be hit")
	assert_eq(creep_out.hp, creep_out.max_hp, "Creep at 9.05 m must NOT be hit")


# ------------------------------------------------------------------------------
# 3. Harbor Recall Slot Saturation & CreepAI Leash Boundary
# ------------------------------------------------------------------------------

func test_harbor_recall_when_all_three_spawn_slots_blocked_separates_cleanly() -> void:
	var sim := SimWorld.new()
	var pose0: Dictionary = ArenaLayout.get_spawn_pose(GameConstants.TEAM_CORAL, 0)
	var forward: Vector2 = Vector2.from_angle(float(pose0["heading"]))
	# A single Brig 2.5 m astern of Harbor center is within 6.2 m of all 3 spawn poses.
	var blocker_pos: Vector2 = (pose0["pos"] as Vector2) - forward * 2.5
	sim.setup_match({
		"players": [
			{"id": 1, "team": GameConstants.TEAM_CORAL, "hull_id": GameConstants.HULL_BRIG, "slot_idx": 0, "pos": blocker_pos},
			{"id": 2, "team": GameConstants.TEAM_CORAL, "hull_id": GameConstants.HULL_BRIG, "slot_idx": 1, "pos": Vector2(100.0, 80.0)},
		],
	})
	var recaller := sim.world.get_ship_by_id(2)
	sim.submit_command(2, PlayerCommand.new(1, Vector2.ZERO, Vector2.ZERO, GameConstants.ABILITY_MASK_RECALL))
	sim.step(GameConstants.SIM_DT)
	sim.submit_command(2, PlayerCommand.new(2, Vector2.ZERO, Vector2.ZERO, 0))
	for _i in range(125):
		sim.step(GameConstants.SIM_DT)

	assert_true(recaller.docked, "Recaller must arrive docked in Harbor")
	var blocker := sim.world.get_ship_by_id(1)
	assert_true(recaller.pos.distance_to(blocker.pos) >= recaller.radius + blocker.radius - EPS, "Recalled ship must not remain overlapping Harbor blocker")


func test_creep_ai_12m_leash_boundary_and_waypoint_progression() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [
			{"id": 1, "team": GameConstants.TEAM_VIOLET, "hull_id": GameConstants.HULL_SLOOP, "pos": Vector2(115.0, 30.0)},
		],
	})
	var creep := _spawn_isolated_creep(sim, GameConstants.TEAM_CORAL, Vector2(100.0, 30.0), GameConstants.LANE_NORTH)
	creep.lane_anchor = Vector2(100.0, 30.0)
	creep.waypoint_idx = 4

	# At 11.9 m from lane_anchor, creep still pursues/engages
	creep.pos = Vector2(111.9, 30.0)
	sim.step(GameConstants.SIM_DT)
	assert_ne(creep.target_kind, -1, "Creep within 12 m leash must not enter leash-return")

	# At 12.1 m from lane_anchor, creep drops aggro and returns
	creep.pos = Vector2(112.1, 30.0)
	sim.step(GameConstants.SIM_DT)
	assert_eq(creep.target_kind, -1, "Creep > 12 m from lane_anchor must leash back")


# ------------------------------------------------------------------------------
# 4. Reproducible Bug Regressions (Expected Behavior Assertions)
# ------------------------------------------------------------------------------

func test_lightning_coil_no_chain_target_does_not_spawn_offmap_arc() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(100.0, 30.0),
				"weapons": [GameConstants.WEAPON_COIL],
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_BRIG,
				"pos": Vector2(112.0, 30.0),
			},
		],
	})
	sim.step(GameConstants.SIM_DT)
	var events: Dictionary = sim.drain_events()
	var fx := EffectsView2D.new()
	track(fx)
	fx.ingest_events(events)
	# Only 1 primary arc should be created when no secondary chain target exists (not a bogus arc to (-1, -1)).
	assert_eq(fx._lightning_arcs.size(), 1, "Lightning Coil without chain target must draw 1 arc, not a spurious arc to (-1, -1)")


func test_simultaneous_stronghold_destruction_is_draw_not_team_bias() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": ArenaLayout.VIOLET_STRONGHOLD_POS + Vector2(-12.0, 0.0),
				"weapons": [GameConstants.WEAPON_COIL],
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": ArenaLayout.CORAL_STRONGHOLD_POS + Vector2(12.0, 0.0),
				"weapons": [GameConstants.WEAPON_COIL],
			},
		],
	})
	var coral_sh: WorldState.StructureState = sim.world.get_structure_by_id(1)
	var violet_sh: WorldState.StructureState = sim.world.get_structure_by_id(4)
	coral_sh.hp = 50.0
	violet_sh.hp = 50.0

	sim.step(GameConstants.SIM_DT)
	assert_false(coral_sh.alive)
	assert_false(violet_sh.alive)
	assert_eq(sim.world.match_phase, GameConstants.MATCH_ENDED)
	assert_eq(sim.world.winner_team, GameConstants.TEAM_NONE, "Simultaneous Stronghold destruction must result in Draw (TEAM_NONE), not bias TEAM_VIOLET")


func test_harbor_shop_dpad_down_navigates_vertical_weapon_cards_and_no_gui_focus_trap() -> void:
	var shop := HarborShopView.new()
	track(shop)
	shop.set_open(true)
	shop.update_from_snapshot({
		"match_phase": GameConstants.MATCH_PLAYING,
		"ships": [{
			"id": 1,
			"gold": 1000,
			"hull_id": GameConstants.HULL_SLOOP,
			"docked": true,
			"alive": true,
			"weapons": [0, 0, 0, 0],
		}],
	}, 1)

	var actions: Array[Dictionary] = []
	shop.shop_action_requested.connect(func(atype: int, slot_i: int, item_i: int) -> void:
		actions.append({"action_type": atype, "slot_idx": slot_i, "item_id": item_i})
	)

	# Pressing D-Pad Down once from initial focus (Cannon) should step vertically to Mortar,
	# not skip Mortar/Harpoon/Coil straight into Equipped Slots.
	shop.move_focus(0, 1)
	shop.confirm_focused()
	assert_eq(actions.size(), 1, "Confirming after 1 D-Pad Down must buy the 2nd vertical weapon card (Mortar)")
	assert_eq(int(actions[0]["item_id"]), GameConstants.WEAPON_MORTAR)

	# Verify full vertical D-Pad navigation through cards -> 2x2 slots -> hull swap -> wrap
	shop.move_focus(0, 1) # card 2 (Harpoon)
	shop.move_focus(0, 1) # card 3 (Coil)
	shop.move_focus(0, 1) # row 1, slot 0
	shop.move_focus(1, 0) # row 1, slot 1
	shop.move_focus(0, 1) # row 1, slot 3
	shop.move_focus(0, 1) # row 2 (Hull Swap)
	shop.confirm_focused()
	assert_eq(actions.size(), 2, "D-Pad Down through cards and 2x2 slots must reach Hull Swap")
	assert_eq(int(actions[1]["action_type"]), GameConstants.SHOP_SWAP_HULL)

	# Verify HUD / Shop buttons use FOCUS_NONE so Space/A doesn't double-trigger GUI buttons.
	assert_eq(shop._close_btn.focus_mode, Control.FOCUS_NONE, "Shop close button must use FOCUS_NONE")
	for btn in shop._weapon_buttons:
		assert_eq(btn.focus_mode, Control.FOCUS_NONE, "Shop weapon card buttons must use FOCUS_NONE")
	for sbtn in shop._slot_buttons:
		assert_eq(sbtn.focus_mode, Control.FOCUS_NONE, "Shop equipped slot buttons must use FOCUS_NONE")
	assert_eq(shop._hull_swap_btn.focus_mode, Control.FOCUS_NONE, "Shop hull swap button must use FOCUS_NONE")


func test_hud_view_handles_null_and_empty_snapshot_and_clears_end_banner_on_rematch() -> void:
	var hud := HUDView.new()
	track(hud)
	# reset_for_match() builds the UI cleanly without invoking editor-guarded _ready().
	hud.reset_for_match()

	assert_eq(hud._docked_hint_btn.focus_mode, Control.FOCUS_NONE, "HUD shop toggle button must use FOCUS_NONE")
	assert_eq(hud._play_again_btn.focus_mode, Control.FOCUS_NONE, "HUD play again button must use FOCUS_NONE")

	# Null and empty snapshots must never crash
	hud.update_from_snapshot(null, -1, false)
	hud.update_from_snapshot({}, -1, false)

	# Empty ships + MATCH_ENDED Draw must not leave stale "VICTORY!" title
	hud.update_from_snapshot({
		"match_time": 120.0,
		"match_phase": GameConstants.MATCH_ENDED,
		"winner_team": GameConstants.TEAM_NONE,
		"ships": [],
	}, 1, false)
	assert_true(hud._end_panel.visible)
	assert_eq(hud._end_title_label.text, "DRAW!")

	# reset_for_match() must immediately clear the end-match banner before first rematch snapshot
	hud.reset_for_match()
	assert_false(hud._end_panel.visible, "HUDView.reset_for_match() must hide end-match banner")
	assert_false(hud._respawn_panel.visible)
	assert_false(hud._recall_channel_panel.visible)


func test_net_session_late_peer_connect_during_match_does_not_kick_client_to_lobby() -> void:
	var host := _make_session()
	var client_a := _make_session()
	var client_b := _make_session()

	var sim := SimWorld.new()
	host.bind_sim_world(sim)
	assert_eq(host.host_match(REGRESSION_PORT, 5, {"match_size": 2, "fill_bots": true}), OK)
	assert_eq(client_a.join_match("127.0.0.1", REGRESSION_PORT, {"team": GameConstants.TEAM_VIOLET}), OK)

	for _i in range(120):
		host.poll_network(0.016)
		client_a.poll_network(0.016)
		if client_a.is_client_connected() and client_a.get_roster().size() >= 2:
			break
	assert_true(client_a.is_client_connected())

	host.host_start_match()
	for _i in range(60):
		host.poll_network(0.016)
		client_a.poll_network(0.016)
		if client_a.get_local_ship_id() > 0:
			break
	assert_gt(client_a.get_local_ship_id(), 0)

	var client_a_lobby_updates_during_match: int = 0
	client_a.lobby_updated.connect(func(_r: Array) -> void:
		client_a_lobby_updates_during_match += 1
	)

	# Late peer connects while match is active
	assert_eq(client_b.join_match("127.0.0.1", REGRESSION_PORT, {"team": GameConstants.TEAM_CORAL}), OK)
	for _i in range(90):
		host.poll_network(0.016)
		client_a.poll_network(0.016)
		client_b.poll_network(0.016)

	assert_eq(
		client_a_lobby_updates_during_match,
		0,
		"Active playing clients must NOT receive lobby_updated broadcasts when a peer connects mid-match"
	)

	client_b.disconnect_session()
	client_a.disconnect_session()
	host.disconnect_session()


func test_net_session_match_ended_interpolation_convergence() -> void:
	var session := _make_session()

	var make_snap := func(tick_val: int, phase: int, winner: int, sh_hp: float) -> WorldState.TeamSnapshot:
		var s := WorldState.TeamSnapshot.new()
		s.team_id = GameConstants.TEAM_CORAL
		s.tick = tick_val
		s.match_time = float(tick_val) * GameConstants.SIM_DT
		s.match_phase = phase
		s.winner_team = winner
		s.ships.append({
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"alive": true,
			"pos": Vector2(100.0, 80.0),
			"vel": Vector2.ZERO,
			"heading": 0.0,
		})
		s.structures.append({
			"id": 4,
			"team": GameConstants.TEAM_VIOLET,
			"kind": GameConstants.STRUCT_STRONGHOLD,
			"lane": -1,
			"pos": ArenaLayout.VIOLET_STRONGHOLD_POS,
			"hp": sh_hp,
			"max_hp": GameConstants.STRONGHOLD_MAX_HP,
		})
		return s

	# Buffer has PLAYING at ticks 30 & 31, and MATCH_ENDED at tick 35.
	# Even though render_time (35/30 - 0.100) sits between ticks 31 and 35,
	# get_interpolated_snapshot() must immediately converge to MATCH_ENDED.
	session.push_snapshot_to_buffer(make_snap.call(30, GameConstants.MATCH_PLAYING, GameConstants.TEAM_NONE, 120.0))
	session.push_snapshot_to_buffer(make_snap.call(31, GameConstants.MATCH_PLAYING, GameConstants.TEAM_NONE, 60.0))
	session.push_snapshot_to_buffer(make_snap.call(35, GameConstants.MATCH_ENDED, GameConstants.TEAM_CORAL, 0.0))

	var converged: WorldState.TeamSnapshot = session.get_interpolated_snapshot()
	assert_true(converged != null)
	assert_eq(converged.match_phase, GameConstants.MATCH_ENDED, "Interpolation buffer must converge immediately on MATCH_ENDED")
	assert_eq(converged.winner_team, GameConstants.TEAM_CORAL)
	assert_eq(float(converged.structures[0]["hp"]), 0.0)

	# Rematch / restarted lower-tick snapshot must cleanly flush old buffer.
	session.push_snapshot_to_buffer(make_snap.call(2, GameConstants.MATCH_PLAYING, GameConstants.TEAM_NONE, GameConstants.STRONGHOLD_MAX_HP))
	var restarted: WorldState.TeamSnapshot = session.get_interpolated_snapshot()
	assert_eq(restarted.tick, 2)
	assert_eq(restarted.match_phase, GameConstants.MATCH_PLAYING)


func test_effects_view_remote_client_mortar_and_projectile_visual_simulation() -> void:
	var arena := ArenaView2D.new()
	track(arena)
	arena._ready()

	var empty_snap := WorldState.TeamSnapshot.new()
	arena.render_snapshot(empty_snap, 1, {}, true)
	var fx: EffectsView2D = arena.get_effects_view()
	assert_true(fx != null)
	assert_true(fx.remote_client_mode, "ArenaView2D.render_snapshot(..., true) must enable remote_client_mode")

	# 1) Mortar lob simulation on remote client
	fx.ingest_events({
		"projectile_events": [{
			"proj_id": 201,
			"team": GameConstants.TEAM_CORAL,
			"proj_kind": GameConstants.WEAPON_MORTAR,
			"origin": Vector2(40.0, 40.0),
			"vel_or_target": Vector2(60.0, 40.0),
			"flight_t": 1.40,
			"chain_target": Vector2(-1.0, -1.0),
		}],
		"damage_events": [],
		"ability_events": [],
	})
	assert_eq(fx._client_projectiles.size(), 1)
	assert_true(bool(fx._client_projectiles[0]["is_lobbed"]))

	fx._process(0.70)
	assert_eq(fx._client_projectiles.size(), 1)
	assert_true((fx._client_projectiles[0]["pos"] as Vector2).distance_to(Vector2(50.0, 40.0)) < 0.05)

	fx._process(0.80)
	assert_eq(fx._client_projectiles.size(), 0, "Client Mortar projectile must expire after flight_t")

	# 2) Flat Cannon projectile advances & expires on matching non-AoE damage event
	fx.ingest_events({
		"projectile_events": [{
			"proj_id": 202,
			"team": GameConstants.TEAM_CORAL,
			"proj_kind": GameConstants.WEAPON_CANNON,
			"origin": Vector2(40.0, 40.0),
			"vel_or_target": Vector2(34.0, 0.0),
			"flight_t": 1.0,
			"chain_target": Vector2(-1.0, -1.0),
		}],
		"damage_events": [],
		"ability_events": [],
	})
	fx._process(0.25)
	assert_eq(fx._client_projectiles.size(), 1)
	assert_true((fx._client_projectiles[0]["pos"] as Vector2).distance_to(Vector2(48.5, 40.0)) < 0.05)

	fx.ingest_events({
		"projectile_events": [],
		"damage_events": [{
			"target_id": 2,
			"source_id": 1,
			"dmg_hp": 55.0,
			"status_flags": 0,
			"kill_bounty": 0,
			"pos": Vector2(48.5, 40.0),
		}],
		"ability_events": [],
	})
	assert_eq(fx._client_projectiles.size(), 0, "Matching damage event must expire client projectile")

	# 3) Bounty-only hero kill popup formats "+150g" instead of "-0 (+150g)"
	fx.ingest_events({
		"projectile_events": [],
		"damage_events": [{
			"target_id": 2,
			"source_id": 1,
			"dmg_hp": 0.0,
			"status_flags": GameConstants.STATUS_KILL,
			"kill_bounty": 150,
			"pos": Vector2(80.0, 80.0),
		}],
		"ability_events": [],
	})
	assert_eq(String(fx._damage_popups[fx._damage_popups.size() - 1]["text"]), "+150g")

	arena.render_snapshot(empty_snap, 1, {}, false)
	assert_false(fx.remote_client_mode, "ArenaView2D.render_snapshot(..., false) must disable remote_client_mode")


func test_snapshot_codec_negative_ability_target_and_shop_auto_slot_round_trip() -> void:
	var ab_dec := SnapshotCodec.decode_event(SnapshotCodec.encode_event(SnapshotCodec.EVENT_ABILITY_CAST, {
		"ship_id": 1,
		"ability_id": GameConstants.ABILITY_EVENT_GALE_SURGE,
		"origin": Vector2(5.0, 4.0),
		"target": Vector2(-9.0, -4.0),
	}))
	assert_true((ab_dec["payload"]["target"] as Vector2).distance_to(Vector2(-9.0, -4.0)) < 0.05, "Negative Gale Surge target must round-trip via signed s16")

	var shop_dec := SnapshotCodec.decode_event(SnapshotCodec.encode_event(SnapshotCodec.EVENT_SHOP_ACTION, {
		"action_type": GameConstants.SHOP_BUY,
		"slot_idx": -1,
		"item_id": GameConstants.WEAPON_CANNON,
	}))
	assert_eq(int(shop_dec["payload"]["slot_idx"]), -1, "Auto-slot -1 must round-trip via signed s8")


func test_local_input_collector_reset_aim_state_clears_mouse_aim() -> void:
	var collector := LocalInputCollector.new()
	track(collector)
	collector._has_mouse_aim = true
	collector.reset_aim_state()
	assert_false(collector._has_mouse_aim)
	var cmd: PlayerCommand = collector.collect_command(Vector2(24.0, 136.0))
	assert_eq(cmd.aim_vec, Vector2.ZERO)


func test_authoritative_mortar_projectile_travels_from_origin_to_target_pos() -> void:
	var sim := SimWorld.new()
	var shooter_pos := Vector2(100.0, 30.0)
	var target_pos := Vector2(128.0, 30.0)
	sim.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": shooter_pos,
				"heading": 0.0,
				"weapons": [GameConstants.WEAPON_MORTAR],
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_BRIG,
				"pos": target_pos,
				"heading": PI,
			},
		],
	})

	# Tick 1 fires the Mortar and steps projectile flight_t by 1 * SIM_DT.
	sim.step(GameConstants.SIM_DT)
	assert_eq(sim.world.projectiles.size(), 1, "Expected 1 active Mortar projectile after firing")
	var mortar: WorldState.ProjectileState = sim.world.projectiles[0]
	assert_true(mortar.is_lobbed)
	assert_true(mortar.origin_pos.distance_to(shooter_pos) < EPS, "Mortar origin_pos should match shooter position")
	assert_true(mortar.target_pos.distance_to(target_pos) < 0.5, "Mortar target_pos should be near stationary target")

	# Advance 20 more ticks (21 ticks total = 0.70 s, half of 1.40 s flight time).
	for _i in range(20):
		sim.step(GameConstants.SIM_DT)

	var expected_mid: Vector2 = mortar.origin_pos.lerp(mortar.target_pos, 0.5)
	assert_true(mortar.pos.distance_to(expected_mid) < 0.5, "Mortar sim pos should reach midpoint at half flight time")
	assert_true(mortar.pos.distance_to(mortar.origin_pos) > 10.0, "Mortar sim pos must travel away from origin")

	var snap: WorldState.WorldSnapshot = sim.build_snapshot()
	assert_eq(snap.projectiles.size(), 1)
	var snap_pos: Vector2 = snap.projectiles[0]["pos"]
	assert_true(snap_pos.distance_to(expected_mid) < 0.5, "Mortar snapshot pos should match midpoint")

	# Advance past 1.40 s total flight time (25 more ticks).
	for _i in range(25):
		sim.step(GameConstants.SIM_DT)

	assert_eq(sim.world.projectiles.size(), 0, "Mortar projectile should expire after detonation")
	var target_brig: ShipState = sim.world.get_ship_by_id(2)
	assert_true(absf((target_brig.max_hp - target_brig.hp) - 135.0) < EPS, "Mortar detonation must deal 135 AoE damage")


func test_sloop_can_pass_through_north_and_south_island_narrows() -> void:
	var islands: Array[Dictionary] = ArenaLayout.get_islands()
	var north_circle: Dictionary = islands[0]
	var south_circle: Dictionary = islands[1]
	var nw_capsule: Dictionary = islands[4]
	var se_capsule: Dictionary = islands[5]

	var gap_fn := func(circle_isl: Dictionary, cap_isl: Dictionary) -> float:
		var c_pos: Vector2 = circle_isl["pos"]
		var c_rad: float = float(circle_isl["radius"])
		var cap_pos: Vector2 = cap_isl["pos"]
		var cap_rad: float = float(cap_isl["radius"])
		var half_len: float = float(cap_isl["half_len"])
		var axis: Vector2 = Vector2.from_angle(float(cap_isl["angle"]))
		var proj: float = clampf((c_pos - cap_pos).dot(axis), -half_len, half_len)
		var closest_spine: Vector2 = cap_pos + axis * proj
		return c_pos.distance_to(closest_spine) - c_rad - cap_rad

	var north_gap: float = gap_fn.call(north_circle, nw_capsule)
	var south_gap: float = gap_fn.call(south_circle, se_capsule)
	assert_true(absf(north_gap - south_gap) < 1e-4, "North and South narrows must remain point-symmetric")
	assert_true(north_gap >= 5.5, "North narrow (%.2f m) must cleanly fit Zephyr Sloop (4.8 m dia)" % north_gap)
	assert_true(north_gap < 6.2, "North narrow (%.2f m) must remain tighter than Ironclad Brig (6.2 m dia)" % north_gap)

	# North narrow end-to-end passage
	var sim_n := SimWorld.new()
	sim_n.setup_match({
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"pos": Vector2(120.5, 45.0),
			"heading": PI * 0.5,
		}],
	})
	var cmd_south := PlayerCommand.new(1, Vector2(0.0, 1.0), Vector2.ZERO, 0)
	for _i in range(90):
		sim_n.submit_command(1, cmd_south)
		sim_n.step(GameConstants.SIM_DT)
		var s := sim_n.world.get_ship_by_id(1)
		assert_true(s.pos.x > 112.0 and s.pos.x < 128.0, "Sloop deflected out of North narrow at x=%.2f" % s.pos.x)
		assert_eq(s.hp, s.max_hp)
	assert_gt(sim_n.world.get_ship_by_id(1).pos.y, 70.0, "Sloop should sail cleanly south through North narrow")

	# South narrow end-to-end passage (symmetric)
	var sim_s := SimWorld.new()
	sim_s.setup_match({
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"pos": Vector2(139.5, 115.0),
			"heading": -PI * 0.5,
		}],
	})
	var cmd_north := PlayerCommand.new(1, Vector2(0.0, -1.0), Vector2.ZERO, 0)
	for _i in range(90):
		sim_s.submit_command(1, cmd_north)
		sim_s.step(GameConstants.SIM_DT)
		var s := sim_s.world.get_ship_by_id(1)
		assert_true(s.pos.x > 132.0 and s.pos.x < 148.0, "Sloop deflected out of South narrow at x=%.2f" % s.pos.x)
		assert_eq(s.hp, s.max_hp)
	assert_true(sim_s.world.get_ship_by_id(1).pos.y < 90.0, "Sloop should sail cleanly north through South narrow")


func test_ships_retain_coasting_momentum_when_throttle_released() -> void:
	var prop := DirectionalInertiaPropulsion.new()
	var sloop := ShipState.new()
	sloop.apply_hull_stats(GameConstants.HULL_SLOOP, false)
	sloop.heading = 0.0
	sloop.vel = Vector2(13.5, 0.0)

	var brig := ShipState.new()
	brig.apply_hull_stats(GameConstants.HULL_BRIG, false)
	brig.heading = 0.0
	brig.vel = Vector2(9.5, 0.0)

	var neutral_cmd := PlayerCommand.new(1, Vector2.ZERO, Vector2.ZERO, 0)
	for _i in range(30): # 1.0 s of coasting at 30 Hz
		prop.step(sloop, neutral_cmd, GameConstants.SIM_DT)
		prop.step(brig, neutral_cmd, GameConstants.SIM_DT)

	assert_true(absf(sloop.vel.x - 13.5 * exp(-0.65 * 1.0)) < 0.15, "Sloop should coast along forward_drag = 0.65 /s")
	assert_gt(sloop.vel.x, 6.5, "Sloop should retain >48%% speed after 1.0 s coasting")
	assert_true(absf(brig.vel.x - 9.5 * exp(-0.40 * 1.0)) < 0.15, "Brig should coast along forward_drag = 0.40 /s")
	assert_gt(brig.vel.x, 6.0, "Brig should retain >63%% speed after 1.0 s coasting")
	assert_gt(brig.vel.x / 9.5, sloop.vel.x / 13.5, "Brig must retain higher fraction of cruising speed than Sloop")
