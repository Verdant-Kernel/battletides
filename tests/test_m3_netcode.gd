@tool
class_name TestM3Netcode
extends McpTestSuite
## Milestone 3 black-box acceptance & regression suite for ENet multiplayer:
## VisibilityFilter, binary SnapshotCodec, ~100 ms interpolation buffer,
## synchronous localhost ENet loopback (handshake/input/shop/snapshot/events),
## and LobbyView / GameController instantiation.

const TEST_PORT: int = 17777
const EPS := 0.05

var _sessions: Array[NetSession] = []


func suite_name() -> String:
	return "m3_netcode"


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


# ------------------------------------------------------------------------------
# 1. VisibilityFilter Pass-Through Contract
# ------------------------------------------------------------------------------

func test_visibility_filter_pass_through_preserves_full_world_snapshot() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"match_size": 2,
		"fill_bots": true,
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"weapons": [GameConstants.WEAPON_CANNON],
		}],
	})
	# Step 3.2 s so first creep wave spawns (12 creeps)
	for _i in range(96):
		sim.step(GameConstants.SIM_DT)

	var ws: WorldState.WorldSnapshot = sim.build_snapshot()
	var vf := VisibilityFilter.new()
	var ts: WorldState.TeamSnapshot = vf.filter_snapshot(ws, GameConstants.TEAM_CORAL)

	assert_true(ts is WorldState.TeamSnapshot)
	assert_eq(ts.team_id, GameConstants.TEAM_CORAL)
	assert_eq(ts.tick, ws.tick)
	assert_eq(ts.match_time, ws.match_time)
	assert_eq(ts.match_phase, ws.match_phase)
	assert_eq(ts.winner_team, ws.winner_team)
	assert_eq(ts.ships.size(), ws.ships.size())
	assert_eq(ts.creeps.size(), ws.creeps.size())
	assert_eq(ts.structures.size(), ws.structures.size())
	assert_eq(ts.projectiles.size(), ws.projectiles.size())

	# Ensure TeamSnapshot dicts are independent copies
	if not ts.ships.is_empty():
		ts.ships[0]["gold"] = 99999
		assert_ne(ws.ships[0]["gold"], 99999)


# ------------------------------------------------------------------------------
# 2. SnapshotCodec Binary Packing & Byte Budget
# ------------------------------------------------------------------------------

func test_snapshot_codec_input_snapshot_and_events_round_trip_and_byte_budget() -> void:
	# 1) ClientInputPacket: 10 B round-trip
	var cmd_in := PlayerCommand.new(
		4242,
		Vector2(0.75, -0.50),
		Vector2(-0.60, 0.80),
		GameConstants.ABILITY_MASK_HULL | GameConstants.ABILITY_MASK_RECALL
	)
	var cmd_bytes: PackedByteArray = SnapshotCodec.encode_input(cmd_in)
	assert_eq(cmd_bytes.size(), 10, "ClientInputPacket must pack into exactly 10 bytes")
	var cmd_out: PlayerCommand = SnapshotCodec.decode_input(cmd_bytes)
	assert_eq(cmd_out.seq, 4242)
	assert_true(cmd_out.steer_vec.distance_to(cmd_in.steer_vec) < 0.02)
	assert_true(cmd_out.aim_vec.distance_to(cmd_in.aim_vec) < 0.02)
	assert_eq(cmd_out.ability_mask, cmd_in.ability_mask)

	# 2) WorldSnapshotPacket for full 3v3 (6 ships, 18 creeps, 6 structures): ~320-580 B
	var snap_in := WorldState.TeamSnapshot.new()
	snap_in.team_id = GameConstants.TEAM_CORAL
	snap_in.tick = 1800
	snap_in.match_time = 60.0
	snap_in.match_phase = GameConstants.MATCH_PLAYING
	snap_in.winner_team = GameConstants.TEAM_NONE

	for i in range(6):
		var team_id: int = GameConstants.TEAM_CORAL if i < 3 else GameConstants.TEAM_VIOLET
		var hull_id: int = GameConstants.HULL_SLOOP if (i % 2) == 0 else GameConstants.HULL_BRIG
		snap_in.ships.append({
			"id": i + 1,
			"team": team_id,
			"hull_id": hull_id,
			"is_bot": i > 0,
			"pos": Vector2(30.0 + float(i) * 20.0, 40.0 + float(i) * 12.0),
			"vel": Vector2(6.5, -3.25),
			"heading": -1.25 + float(i) * 0.4,
			"hp": 725.0,
			"max_hp": 900.0 if hull_id == GameConstants.HULL_SLOOP else 1450.0,
			"alive": true,
			"respawn_t": 0.0,
			"docked": (i == 0),
			"gold": 640 + i * 50,
			"kills": i,
			"deaths": 1,
			"assists": 2,
			"weapons": [
				GameConstants.WEAPON_CANNON,
				GameConstants.WEAPON_MORTAR,
				GameConstants.WEAPON_HARPOON,
				GameConstants.WEAPON_COIL,
			],
			"hull_cd": 4.5,
			"recall_cd": 12.0,
			"recall_channel": 1.5 if i == 0 else 0.0,
			"slow_pct": 0.25 if i == 1 else 0.0,
			"slow_t": 1.0 if i == 1 else 0.0,
		})

	for c_i in range(18):
		snap_in.creeps.append({
			"id": 200 + c_i,
			"team": GameConstants.TEAM_CORAL if c_i < 9 else GameConstants.TEAM_VIOLET,
			"lane": c_i % 2,
			"pos": Vector2(50.0 + float(c_i) * 8.0, 30.0 + float(c_i % 2) * 100.0),
			"heading": 0.35,
			"hp": 180.0,
			"max_hp": GameConstants.CREEP_MAX_HP,
		})

	for st in ArenaLayout.get_initial_structures():
		snap_in.structures.append({
			"id": int(st["id"]),
			"team": int(st["team"]),
			"kind": int(st["kind"]),
			"lane": int(st["lane"]),
			"pos": st["pos"],
			"hp": float(st["max_hp"]) - 250.0,
			"max_hp": float(st["max_hp"]),
		})

	var snap_bytes: PackedByteArray = SnapshotCodec.encode_snapshot(snap_in)
	assert_true(
		snap_bytes.size() >= 320 and snap_bytes.size() <= 580,
		"3v3 WorldSnapshotPacket size (%d B) must fit ~320-580 B budget" % snap_bytes.size()
	)

	var snap_out: WorldState.TeamSnapshot = SnapshotCodec.decode_snapshot(snap_bytes, GameConstants.TEAM_CORAL)
	assert_eq(snap_out.tick, 1800)
	assert_true(absf(snap_out.match_time - 60.0) < 0.15)
	assert_eq(snap_out.match_phase, GameConstants.MATCH_PLAYING)
	assert_eq(snap_out.winner_team, GameConstants.TEAM_NONE)
	assert_eq(snap_out.ships.size(), 6)
	assert_eq(snap_out.creeps.size(), 18)
	assert_eq(snap_out.structures.size(), 6)

	var s0: Dictionary = snap_out.ships[0]
	assert_eq(int(s0["id"]), 1)
	assert_eq(int(s0["team"]), GameConstants.TEAM_CORAL)
	assert_eq(int(s0["hull_id"]), GameConstants.HULL_SLOOP)
	assert_false(bool(s0["is_bot"]))
	assert_true(bool(s0["docked"]))
	assert_true((s0["pos"] as Vector2).distance_to(Vector2(30.0, 40.0)) < EPS)
	assert_true((s0["vel"] as Vector2).distance_to(Vector2(6.5, -3.25)) < EPS)
	assert_true(absf(float(s0["heading"]) - (-1.25)) < 0.01)
	assert_eq(roundi(float(s0["hp"])), 725)
	assert_eq(int(s0["gold"]), 640)
	assert_eq(s0["weapons"], [1, 2, 3, 4])
	assert_true(absf(float(s0["hull_cd"]) - 4.5) < 0.15)
	assert_true(absf(float(s0["recall_channel"]) - 1.5) < 0.15)

	var st0: Dictionary = snap_out.structures[0]
	assert_eq(int(st0["id"]), 1)
	assert_eq(int(st0["kind"]), GameConstants.STRUCT_STRONGHOLD)
	assert_eq(int(st0["lane"]), -1)
	assert_eq(roundi(float(st0["hp"])), roundi(GameConstants.STRONGHOLD_MAX_HP - 250.0))

	# 3) Ch 2/3 Event round-trips
	var proj_ev := {
		"proj_id": 512,
		"team": GameConstants.TEAM_VIOLET,
		"proj_kind": GameConstants.PROJ_TOWER,
		"origin": Vector2(155.0, 30.0),
		"vel_or_target": Vector2(-30.0, 12.0),
		"flight_t": 0.75,
		"chain_target": Vector2(140.0, 45.0),
	}
	var proj_dec := SnapshotCodec.decode_event(SnapshotCodec.encode_event(SnapshotCodec.EVENT_PROJECTILE_SPAWN, proj_ev))
	assert_eq(int(proj_dec["kind"]), SnapshotCodec.EVENT_PROJECTILE_SPAWN)
	assert_eq(int(proj_dec["payload"]["proj_id"]), 512)
	assert_eq(int(proj_dec["payload"]["proj_kind"]), GameConstants.PROJ_TOWER)
	assert_true((proj_dec["payload"]["origin"] as Vector2).distance_to(Vector2(155.0, 30.0)) < EPS)
	assert_true((proj_dec["payload"]["vel_or_target"] as Vector2).distance_to(Vector2(-30.0, 12.0)) < EPS)

	var dmg_ev := {
		"target_id": 2,
		"source_id": 1,
		"dmg_hp": 135.0,
		"status_flags": GameConstants.STATUS_AOE,
		"kill_bounty": 150,
		"pos": Vector2(120.0, 75.0),
	}
	var dmg_dec := SnapshotCodec.decode_event(SnapshotCodec.encode_event(SnapshotCodec.EVENT_COMBAT_DAMAGE, dmg_ev))
	assert_eq(int(dmg_dec["kind"]), SnapshotCodec.EVENT_COMBAT_DAMAGE)
	assert_eq(int(dmg_dec["payload"]["target_id"]), 2)
	assert_eq(roundi(float(dmg_dec["payload"]["dmg_hp"])), 135)
	assert_eq(int(dmg_dec["payload"]["kill_bounty"]), 150)

	var ab_ev := {
		"ship_id": 1,
		"ability_id": GameConstants.ABILITY_EVENT_TIDAL_ANCHOR,
		"origin": Vector2(80.0, 60.0),
		"target": Vector2(88.0, 62.0),
	}
	var ab_dec := SnapshotCodec.decode_event(SnapshotCodec.encode_event(SnapshotCodec.EVENT_ABILITY_CAST, ab_ev))
	assert_eq(int(ab_dec["kind"]), SnapshotCodec.EVENT_ABILITY_CAST)
	assert_eq(int(ab_dec["payload"]["ability_id"]), GameConstants.ABILITY_EVENT_TIDAL_ANCHOR)
	assert_true((ab_dec["payload"]["target"] as Vector2).distance_to(Vector2(88.0, 62.0)) < EPS)

	var shop_ev := {
		"action_type": GameConstants.SHOP_BUY,
		"slot_idx": 2,
		"item_id": GameConstants.WEAPON_HARPOON,
	}
	var shop_dec := SnapshotCodec.decode_event(SnapshotCodec.encode_event(SnapshotCodec.EVENT_SHOP_ACTION, shop_ev))
	assert_eq(int(shop_dec["kind"]), SnapshotCodec.EVENT_SHOP_ACTION)
	assert_eq(int(shop_dec["payload"]["action_type"]), GameConstants.SHOP_BUY)
	assert_eq(int(shop_dec["payload"]["slot_idx"]), 2)
	assert_eq(int(shop_dec["payload"]["item_id"]), GameConstants.WEAPON_HARPOON)


# ------------------------------------------------------------------------------
# 3. ~100 ms Interpolation Buffer
# ------------------------------------------------------------------------------

func test_netsession_100ms_interpolation_buffer_lerps_pos_and_heading() -> void:
	var session := _make_session()

	# Push snapshots at ~1.00 s (tick 30), ~1.033 s (tick 31), and ~1.167 s (tick 35).
	# render_time = 35/30 - 0.100 = 1.0667 s -> interpolates 25% from tick 31 to tick 35.
	# Use sub-30 m displacement so teleport break guard (TELEPORT_INTERP_BREAK_DIST_SQ) does not fire.
	var s30 := _make_interp_snap(30, Vector2(10.0, 20.0), PI - 0.2)
	var s31 := _make_interp_snap(31, Vector2(14.0, 24.0), PI - 0.1)
	var s35 := _make_interp_snap(35, Vector2(22.0, 32.0), -PI + 0.3)

	session.push_snapshot_to_buffer(s30)
	session.push_snapshot_to_buffer(s31)
	session.push_snapshot_to_buffer(s35)

	var interp: WorldState.TeamSnapshot = session.get_interpolated_snapshot()
	assert_true(interp != null)
	assert_eq(interp.ships.size(), 1)

	var out_pos: Vector2 = interp.ships[0]["pos"]
	var out_heading: float = float(interp.ships[0]["heading"])
	var expected_pos: Vector2 = Vector2(14.0, 24.0).lerp(Vector2(22.0, 32.0), 0.25)
	var expected_heading: float = lerp_angle(PI - 0.1, -PI + 0.3, 0.25)

	assert_true(
		out_pos.distance_to(expected_pos) < 0.05,
		"Expected interpolated pos %s, got %s" % [str(expected_pos), str(out_pos)]
	)
	assert_true(
		absf(angle_difference(out_heading, expected_heading)) < 1e-3,
		"Expected lerp_angle across +-PI %.4f, got %.4f" % [expected_heading, out_heading]
	)


func _make_interp_snap(tick_val: int, pos_val: Vector2, heading_val: float) -> WorldState.TeamSnapshot:
	var snap := WorldState.TeamSnapshot.new()
	snap.team_id = GameConstants.TEAM_CORAL
	snap.tick = tick_val
	snap.match_time = float(tick_val) * GameConstants.SIM_DT
	snap.match_phase = GameConstants.MATCH_PLAYING
	snap.ships.append({
		"id": 1,
		"team": GameConstants.TEAM_CORAL,
		"hull_id": GameConstants.HULL_SLOOP,
		"alive": true,
		"pos": pos_val,
		"vel": Vector2.ZERO,
		"heading": heading_val,
	})
	return snap


# ------------------------------------------------------------------------------
# 4. Synchronous Localhost ENet Loopback
# ------------------------------------------------------------------------------

func test_live_synchronous_localhost_enet_loopback_handshake_input_shop_snapshot_and_events() -> void:
	var host := _make_session()
	var client := _make_session()

	var sim := SimWorld.new()
	host.bind_sim_world(sim)

	var host_err: Error = host.host_match(TEST_PORT, 5, {
		"match_size": 2,
		"fill_bots": false,
		"team": GameConstants.TEAM_CORAL,
		"hull_id": GameConstants.HULL_SLOOP,
		"display_name": "HostCap",
	})
	assert_eq(host_err, OK, "ENet host_match must bind cleanly on loopback port %d" % TEST_PORT)

	var client_err: Error = client.join_match("127.0.0.1", TEST_PORT, {
		"team": GameConstants.TEAM_VIOLET,
		"hull_id": GameConstants.HULL_BRIG,
		"display_name": "ClientCap",
	})
	assert_eq(client_err, OK, "ENet join_match must initialize client")

	var connected: bool = false
	for _i in range(120):
		host.poll_network(0.016)
		client.poll_network(0.016)
		if host.get_connected_peer_count() >= 1 and client.is_client_connected() and client.get_roster().size() >= 2:
			connected = true
			break

	assert_true(connected, "Host & client must complete ENet handshake and roster sync within 120 synchronous polls")
	assert_eq(client.get_roster().size(), 2)

	var received_events: Array[Dictionary] = []
	client.remote_events_received.connect(func(ev: Dictionary) -> void:
		received_events.append(ev)
	)

	var start_cfg: Dictionary = host.host_start_match()
	assert_eq(start_cfg["players"].size(), 2)

	var match_synced: bool = false
	for _i in range(60):
		host.poll_network(0.016)
		client.poll_network(0.016)
		if client.get_local_ship_id() > 0:
			match_synced = true
			break
	assert_true(match_synced, "Client must receive MatchStart and resolve local ship ID")

	var client_ship_id: int = client.get_local_ship_id()
	var client_ship_on_host: ShipState = sim.world.get_ship_by_id(client_ship_id)
	assert_true(client_ship_on_host != null)
	assert_true(client_ship_on_host.docked)

	# Client sends PlayerCommand (Ch 0) and ShopActionRequest (Ch 3)
	var cmd := PlayerCommand.new(7, Vector2(0.5, 0.5), Vector2(1.0, 0.0), GameConstants.ABILITY_MASK_HULL)
	client.send_input(cmd)
	client.send_shop_action(GameConstants.SHOP_BUY, 0, GameConstants.WEAPON_CANNON)

	# Host receives input & shop action, steps sim, broadcasts snapshot (Ch 1) & events (Ch 2)
	var input_arrived: bool = false
	var shop_applied: bool = false
	for _i in range(30):
		host.poll_network(0.016)
		client.poll_network(0.016)
		if sim.pending_commands.has(client_ship_id):
			input_arrived = true
		if client_ship_on_host.weapons[0] == GameConstants.WEAPON_CANNON:
			shop_applied = true
		if input_arrived and shop_applied:
			break

	assert_true(input_arrived, "Host must receive client PlayerCommand over Ch 0")
	assert_true(shop_applied, "Host must apply client ShopActionRequest over Ch 3")

	sim.step(GameConstants.SIM_DT)
	host.broadcast_events({
		"projectile_events": [{
			"proj_id": 777,
			"team": GameConstants.TEAM_CORAL,
			"proj_kind": GameConstants.WEAPON_CANNON,
			"origin": Vector2(24.0, 136.0),
			"vel_or_target": Vector2(34.0, 0.0),
			"flight_t": 0.5,
			"chain_target": Vector2(-1.0, -1.0),
		}],
		"damage_events": [],
		"ability_events": [{
			"ship_id": client_ship_id,
			"ability_id": GameConstants.ABILITY_EVENT_TIDAL_ANCHOR,
			"origin": client_ship_on_host.pos,
			"target": client_ship_on_host.pos,
		}],
	})

	var snap_and_events_ok: bool = false
	for _i in range(30):
		host.poll_network(GameConstants.SNAPSHOT_DT)
		client.poll_network(GameConstants.SNAPSHOT_DT)
		if client.get_interpolated_snapshot() != null and not received_events.is_empty():
			snap_and_events_ok = true
			break

	assert_true(snap_and_events_ok, "Client must receive 20 Hz snapshots (Ch 1) and reliable events (Ch 2)")
	var client_snap: WorldState.TeamSnapshot = client.get_interpolated_snapshot()
	assert_eq(client_snap.ships.size(), 2)
	assert_gt(client_snap.tick, 0)

	client.disconnect_session()
	host.disconnect_session()


# ------------------------------------------------------------------------------
# 5. Lobby UI & GameController Instantiation
# ------------------------------------------------------------------------------

func test_lobby_view_and_main_scene_net_session_integration() -> void:
	var hud_res: Resource = ResourceLoader.load("res://scenes/hud_layer.tscn")
	assert_true(hud_res is PackedScene)
	var hud_layer: CanvasLayer = (hud_res as PackedScene).instantiate() as CanvasLayer
	track(hud_layer)
	assert_true(hud_layer != null)

	var lobby: LobbyView = hud_layer.get_node_or_null("LobbyView") as LobbyView
	assert_true(lobby != null, "HUDLayer must contain LobbyView")
	lobby.show_setup()
	var cfg: Dictionary = lobby.get_selected_config()
	assert_has_key(cfg, "team")
	assert_has_key(cfg, "hull_id")
	assert_has_key(cfg, "match_size")
	assert_has_key(cfg, "fill_bots")
	lobby.show_online_lobby(true, "Port 7777", "Ready")
	lobby.update_roster([
		{
			"peer_id": 1,
			"ship_id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"is_bot": false,
			"is_host": true,
			"display_name": "Host",
		},
	], 1, 3, true)

	var main_res: Resource = ResourceLoader.load("res://scenes/main.tscn")
	assert_true(main_res is PackedScene)
	var main_inst: Node = (main_res as PackedScene).instantiate()
	track(main_inst)
	assert_true(main_inst is GameController)
	assert_true(main_inst.has_method("start_offline_match"))
	assert_true(main_inst.has_method("get_net_session"))
