@tool
class_name NetSession
extends Node
## Isolated ENet + SceneMultiplayer transport session for BATTLETIDES.
## Never mutates get_tree().multiplayer. Drives 30 Hz client input, 20 Hz host snapshots,
## reliable Ch 2/3 combat & lobby events, and ~100 ms client interpolation buffering.

signal lobby_updated(roster: Array)
signal match_started(config: Dictionary)
signal match_ended(winner_team: int)
signal remote_events_received(events: Dictionary)
signal connection_failed(reason: String)

const CH_INPUT: int = 0
const CH_SNAPSHOT: int = 1
const CH_COMBAT_EVENTS: int = 2
const CH_CONTROL: int = 3
const CHANNEL_COUNT: int = 4

const SNAPSHOT_BUFFER_CAP: int = 64
const TELEPORT_INTERP_BREAK_DIST_SQ: float = 900.0 # 30 m (prevents Harbor Recall smearing)

var _multiplayer: SceneMultiplayer = SceneMultiplayer.new()
var _peer: ENetMultiplayerPeer = null
var _visibility_filter: VisibilityFilter = VisibilityFilter.new()
var _sim_world: SimWorld = null

var _is_host: bool = false
var _is_online: bool = false
var _client_connected: bool = false
var _match_active: bool = false
var _last_match_phase: int = GameConstants.MATCH_LOBBY

var _local_peer_id: int = 0
var _local_ship_id: int = -1
var _local_team_id: int = GameConstants.TEAM_CORAL
var _match_size: int = 2
var _fill_bots: bool = true

var _roster: Array[Dictionary] = []
var _peer_to_ship: Dictionary = {}
var _peer_to_team: Dictionary = {}
var _pending_client_cfg: Dictionary = {}
var _next_lobby_ship_id: int = 1

var _snapshot_accum: float = 0.0
var _input_accum: float = 0.0
var _input_seq: int = 0
var _latest_local_cmd: PlayerCommand = null
var _sent_input_this_tick: bool = false

var _snapshot_buffer: Array[Dictionary] = []
var _latest_server_time: float = 0.0
var _last_buffered_tick: int = -1
var _pending_remote_events: Dictionary = {
	"projectile_events": [],
	"damage_events": [],
	"ability_events": [],
}


func _init() -> void:
	# Standalone SceneMultiplayer requires a non-empty root_path in Godot 4.8+
	# before _process_packet() will dispatch ENet traffic.
	_multiplayer.root_path = NodePath("/root")
	_multiplayer.peer_connected.connect(_on_peer_connected)
	_multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	_multiplayer.connected_to_server.connect(_on_connected_to_server)
	_multiplayer.connection_failed.connect(_on_connection_failed)
	_multiplayer.server_disconnected.connect(_on_server_disconnected)
	_multiplayer.peer_packet.connect(_on_peer_packet)


func _exit_tree() -> void:
	disconnect_session()


func host_match(
	port: int = GameConstants.DEFAULT_PORT,
	max_clients: int = 5,
	host_cfg: Dictionary = {}
) -> Error:
	## Starts an authoritative ENet host session on port with 4 logical channels.
	disconnect_session()

	var enet := ENetMultiplayerPeer.new()
	var err: Error = enet.create_server(port, clampi(max_clients, 1, 32), CHANNEL_COUNT)
	if err != OK:
		connection_failed.emit("Failed to host on port %d (err=%d)" % [port, err])
		return err

	_peer = enet
	_multiplayer.multiplayer_peer = _peer
	_is_host = true
	_is_online = true
	_client_connected = true
	_match_active = false
	_last_match_phase = GameConstants.MATCH_LOBBY
	_local_peer_id = 1

	_match_size = clampi(int(host_cfg.get("match_size", 2)), 2, 3)
	_fill_bots = bool(host_cfg.get("fill_bots", true))

	var host_team: int = _sanitize_team(int(host_cfg.get("team", GameConstants.TEAM_CORAL)))
	var host_hull: int = _sanitize_hull(int(host_cfg.get("hull_id", GameConstants.HULL_SLOOP)))
	var host_name: String = String(host_cfg.get("display_name", "Host Captain"))

	_local_team_id = host_team
	_local_ship_id = 1
	_next_lobby_ship_id = 2

	_roster = [{
		"peer_id": 1,
		"ship_id": 1,
		"team": host_team,
		"hull_id": host_hull,
		"is_bot": false,
		"is_host": true,
		"display_name": host_name,
	}]
	_peer_to_ship[1] = 1
	_peer_to_team[1] = host_team

	lobby_updated.emit(get_roster())
	return OK


func join_match(
	ip: String,
	port: int = GameConstants.DEFAULT_PORT,
	client_cfg: Dictionary = {}
) -> Error:
	## Connects as an ENet client to an authoritative host at ip:port.
	disconnect_session()

	var target_ip: String = ip.strip_edges()
	if target_ip.is_empty():
		target_ip = "127.0.0.1"

	var enet := ENetMultiplayerPeer.new()
	var err: Error = enet.create_client(target_ip, port, CHANNEL_COUNT)
	if err != OK:
		connection_failed.emit("Failed to connect to %s:%d (err=%d)" % [target_ip, port, err])
		return err

	_peer = enet
	_multiplayer.multiplayer_peer = _peer
	_is_host = false
	_is_online = true
	_client_connected = false
	_match_active = false
	_last_match_phase = GameConstants.MATCH_LOBBY
	_local_peer_id = _multiplayer.get_unique_id()
	_pending_client_cfg = client_cfg.duplicate(true)
	_local_team_id = _sanitize_team(int(_pending_client_cfg.get("team", GameConstants.TEAM_VIOLET)))
	return OK


func disconnect_session() -> void:
	## Cleanly closes ENetMultiplayerPeer and resets all session state without touching SceneTree.multiplayer.
	if _multiplayer != null:
		_multiplayer.multiplayer_peer = null
	if _peer != null:
		_peer.close()
		_peer = null

	_is_host = false
	_is_online = false
	_client_connected = false
	_match_active = false
	_last_match_phase = GameConstants.MATCH_LOBBY
	_local_peer_id = 0
	_local_ship_id = -1
	_local_team_id = GameConstants.TEAM_CORAL
	_roster.clear()
	_peer_to_ship.clear()
	_peer_to_team.clear()
	_pending_client_cfg.clear()
	_next_lobby_ship_id = 1
	_snapshot_accum = 0.0
	_input_accum = 0.0
	_input_seq = 0
	_latest_local_cmd = null
	_sent_input_this_tick = false
	_snapshot_buffer.clear()
	_latest_server_time = 0.0
	_last_buffered_tick = -1
	_clear_pending_remote_events()


func bind_sim_world(sim: SimWorld) -> void:
	_sim_world = sim


func set_sim_world(sim: SimWorld) -> void:
	_sim_world = sim


func is_host() -> bool:
	return _is_host


func is_online() -> bool:
	return _is_online


func is_client_connected() -> bool:
	return _client_connected


func get_local_peer_id() -> int:
	return _local_peer_id


func get_local_ship_id() -> int:
	return _local_ship_id


func get_local_team_id() -> int:
	return _local_team_id


func get_match_size() -> int:
	return _match_size


func get_fill_bots() -> bool:
	return _fill_bots


func get_roster() -> Array:
	return _roster.duplicate(true)


func get_connected_peer_count() -> int:
	if _multiplayer == null or _peer == null:
		return 0
	return _multiplayer.get_peers().size()


func request_lobby_update(cfg: Dictionary) -> void:
	## Updates local lobby choices (team, hull_id, display_name, and match_size/fill_bots on host).
	if _is_host:
		if cfg.has("match_size"):
			_match_size = clampi(int(cfg["match_size"]), 2, 3)
		if cfg.has("fill_bots"):
			_fill_bots = bool(cfg["fill_bots"])
		_apply_lobby_preference(1, cfg)
		_broadcast_lobby_update()
		lobby_updated.emit(get_roster())
	elif _is_online and _client_connected:
		for key in cfg.keys():
			_pending_client_cfg[key] = cfg[key]
		var req_bytes: PackedByteArray = SnapshotCodec.encode_event(SnapshotCodec.EVENT_LOBBY_REQUEST, {
			"team": _sanitize_team(int(cfg.get("team", _local_team_id))),
			"hull_id": _sanitize_hull(int(cfg.get("hull_id", _pending_client_cfg.get("hull_id", GameConstants.HULL_SLOOP)))),
			"display_name": String(cfg.get("display_name", _pending_client_cfg.get("display_name", "Sailor"))),
		})
		_send_framed(1, CH_CONTROL, MultiplayerPeer.TRANSFER_MODE_RELIABLE, req_bytes)


func host_start_match() -> Dictionary:
	## Host transition from LOBBY -> PLAYING: builds authoritative match config, initializes SimWorld if bound,
	## and broadcasts MatchStart to all connected clients.
	if not _is_host:
		return {}

	var players: Array[Dictionary] = []
	var team_slots: Dictionary = {
		GameConstants.TEAM_CORAL: 0,
		GameConstants.TEAM_VIOLET: 0,
	}

	_peer_to_ship.clear()
	_peer_to_team.clear()

	for i in range(_roster.size()):
		var entry: Dictionary = _roster[i]
		var peer_id: int = int(entry.get("peer_id", 0))
		var team_id: int = _sanitize_team(int(entry.get("team", GameConstants.TEAM_CORAL)))
		var slot_idx: int = int(team_slots.get(team_id, 0))
		team_slots[team_id] = slot_idx + 1
		var ship_id: int = int(entry.get("ship_id", i + 1))

		entry["ship_id"] = ship_id
		_peer_to_ship[peer_id] = ship_id
		_peer_to_team[peer_id] = team_id

		if peer_id == _local_peer_id:
			_local_ship_id = ship_id
			_local_team_id = team_id

		players.append({
			"id": ship_id,
			"ship_id": ship_id,
			"peer_id": peer_id,
			"team": team_id,
			"hull_id": _sanitize_hull(int(entry.get("hull_id", GameConstants.HULL_SLOOP))),
			"is_bot": bool(entry.get("is_bot", false)),
			"slot_idx": slot_idx,
			"display_name": String(entry.get("display_name", "Captain")),
		})

	var config: Dictionary = {
		"match_size": _match_size,
		"fill_bots": _fill_bots,
		"players": players,
	}

	_snapshot_accum = 0.0
	_match_active = true
	_last_match_phase = GameConstants.MATCH_PLAYING

	if _sim_world != null:
		_sim_world.setup_match(config)

	if _multiplayer.get_peers().size() > 0:
		var start_bytes: PackedByteArray = SnapshotCodec.encode_event(SnapshotCodec.EVENT_MATCH_START, config)
		_send_framed(0, CH_CONTROL, MultiplayerPeer.TRANSFER_MODE_RELIABLE, start_bytes)

	match_started.emit(config)
	return config


func start_online_match() -> Dictionary:
	return host_start_match()


func host_return_to_lobby() -> void:
	## Host transition from ENDED/PLAYING back to LOBBY.
	if not _is_host:
		return
	_match_active = false
	_last_match_phase = GameConstants.MATCH_LOBBY
	if _multiplayer.get_peers().size() > 0:
		var ctrl_bytes: PackedByteArray = SnapshotCodec.encode_event(SnapshotCodec.EVENT_REMATCH_RETURN_LOBBY, {"action": 0})
		_send_framed(0, CH_CONTROL, MultiplayerPeer.TRANSFER_MODE_RELIABLE, ctrl_bytes)
	_broadcast_lobby_update()
	lobby_updated.emit(get_roster())


func poll_network(dt: float) -> void:
	## Pumps isolated SceneMultiplayer packets, emits batched Ch 2 events,
	## broadcasts 20 Hz host snapshots, and sends periodic 30 Hz client inputs.
	if _multiplayer != null and _peer != null:
		_multiplayer.poll()

	_flush_pending_remote_events()

	if not _is_online or _peer == null:
		return

	var clamped_dt: float = maxf(dt, 0.0)

	if _is_host:
		if _match_active and _sim_world != null:
			var world_snap: WorldState.WorldSnapshot = _sim_world.build_snapshot()
			if world_snap.match_phase == GameConstants.MATCH_ENDED and _last_match_phase != GameConstants.MATCH_ENDED:
				_last_match_phase = GameConstants.MATCH_ENDED
				_broadcast_snapshots(world_snap)
				if _multiplayer.get_peers().size() > 0:
					var end_bytes: PackedByteArray = SnapshotCodec.encode_event(SnapshotCodec.EVENT_MATCH_END, {
						"winner_team": world_snap.winner_team,
						"match_time": world_snap.match_time,
					})
					_send_framed(0, CH_CONTROL, MultiplayerPeer.TRANSFER_MODE_RELIABLE, end_bytes)
				match_ended.emit(world_snap.winner_team)
				return

			_snapshot_accum += clamped_dt
			if _snapshot_accum >= GameConstants.SNAPSHOT_DT:
				_snapshot_accum = fmod(_snapshot_accum, GameConstants.SNAPSHOT_DT)
				_broadcast_snapshots(world_snap)
	else:
		_input_accum += clamped_dt
		if _input_accum >= GameConstants.SIM_DT:
			_input_accum = fmod(_input_accum, GameConstants.SIM_DT)
			if not _sent_input_this_tick and _client_connected and _match_active and _latest_local_cmd != null:
				_send_input_packet(_latest_local_cmd)
			_sent_input_this_tick = false


func send_input(cmd: PlayerCommand) -> void:
	## Sends a 30 Hz ClientInputPacket (Ch 0 UNRELIABLE) to host, or submits locally on host.
	if cmd == null:
		return
	var outgoing: PlayerCommand = cmd.duplicate_command()
	if outgoing.seq <= 0:
		_input_seq += 1
		outgoing.seq = _input_seq
	else:
		_input_seq = maxi(_input_seq, outgoing.seq)

	_latest_local_cmd = outgoing

	if _is_host:
		if _sim_world != null and _local_ship_id > 0:
			_sim_world.submit_command(_local_ship_id, outgoing)
		return

	if _is_online and _client_connected and _peer != null:
		_send_input_packet(outgoing)
		_sent_input_this_tick = true


func send_shop_action(action_type: int, slot_idx: int, item_id: int) -> void:
	## Sends a reliable Ch 3 ShopActionRequest to host, or applies locally on host.
	if _is_host:
		if _sim_world != null and _local_ship_id > 0:
			_sim_world.apply_shop_action(_local_ship_id, action_type, slot_idx, item_id)
		return

	if _is_online and _client_connected and _peer != null:
		var bytes: PackedByteArray = SnapshotCodec.encode_event(SnapshotCodec.EVENT_SHOP_ACTION, {
			"action_type": action_type,
			"slot_idx": slot_idx,
			"item_id": item_id,
		})
		_send_framed(1, CH_CONTROL, MultiplayerPeer.TRANSFER_MODE_RELIABLE, bytes)


func broadcast_events(events: Dictionary) -> void:
	## Broadcasts drained SimWorld projectile, combat damage, and ability events on Ch 2 RELIABLE.
	if not _is_host or not _is_online or _peer == null or events.is_empty():
		return
	if _multiplayer.get_peers().is_empty():
		return

	var proj_events: Array = events.get("projectile_events", [])
	for ev_var in proj_events:
		if ev_var is Dictionary:
			var bytes: PackedByteArray = SnapshotCodec.encode_event(SnapshotCodec.EVENT_PROJECTILE_SPAWN, ev_var)
			_send_framed(0, CH_COMBAT_EVENTS, MultiplayerPeer.TRANSFER_MODE_RELIABLE, bytes)

	var dmg_events: Array = events.get("damage_events", [])
	for ev_var in dmg_events:
		if ev_var is Dictionary:
			var bytes: PackedByteArray = SnapshotCodec.encode_event(SnapshotCodec.EVENT_COMBAT_DAMAGE, ev_var)
			_send_framed(0, CH_COMBAT_EVENTS, MultiplayerPeer.TRANSFER_MODE_RELIABLE, bytes)

	var ab_events: Array = events.get("ability_events", [])
	for ev_var in ab_events:
		if ev_var is Dictionary:
			var bytes: PackedByteArray = SnapshotCodec.encode_event(SnapshotCodec.EVENT_ABILITY_CAST, ev_var)
			_send_framed(0, CH_COMBAT_EVENTS, MultiplayerPeer.TRANSFER_MODE_RELIABLE, bytes)


func push_snapshot_to_buffer(snap: WorldState.TeamSnapshot) -> void:
	## Inserts a TeamSnapshot into the ordered interpolation buffer keyed by server_tick * SIM_DT.
	if snap == null:
		return
	var server_time: float = float(snap.tick) * GameConstants.SIM_DT
	if _last_buffered_tick >= 0 and snap.tick < _last_buffered_tick:
		_snapshot_buffer.clear()
		_latest_server_time = 0.0
		_last_buffered_tick = -1

	_latest_server_time = maxf(_latest_server_time, server_time)

	var entry: Dictionary = {
		"tick": snap.tick,
		"server_time": server_time,
		"snap": snap,
	}

	var insert_idx: int = _snapshot_buffer.size()
	for i in range(_snapshot_buffer.size() - 1, -1, -1):
		var existing_tick: int = int(_snapshot_buffer[i]["tick"])
		if existing_tick == snap.tick:
			_snapshot_buffer[i] = entry
			_last_buffered_tick = maxi(_last_buffered_tick, snap.tick)
			return
		if existing_tick < snap.tick:
			insert_idx = i + 1
			break
		insert_idx = i

	_snapshot_buffer.insert(insert_idx, entry)
	_last_buffered_tick = maxi(_last_buffered_tick, snap.tick)
	while _snapshot_buffer.size() > SNAPSHOT_BUFFER_CAP:
		_snapshot_buffer.pop_front()


func get_interpolated_snapshot() -> WorldState.TeamSnapshot:
	## Returns the client snapshot interpolated at render_time = latest_server_time - INTERP_DELAY_SEC (~100 ms),
	## or the filtered host snapshot when running as host.
	if _is_host and _sim_world != null:
		return _visibility_filter.filter_snapshot(_sim_world.build_snapshot(), _local_team_id)

	if _snapshot_buffer.is_empty():
		return null

	var last_idx: int = _snapshot_buffer.size() - 1
	var newest_snap: WorldState.TeamSnapshot = _snapshot_buffer[last_idx]["snap"] as WorldState.TeamSnapshot
	if newest_snap != null and newest_snap.match_phase == GameConstants.MATCH_ENDED:
		return _clone_team_snapshot(newest_snap)

	if _snapshot_buffer.size() == 1:
		return _snapshot_buffer[0]["snap"] as WorldState.TeamSnapshot

	var render_time: float = _latest_server_time - GameConstants.INTERP_DELAY_SEC
	var first_time: float = float(_snapshot_buffer[0]["server_time"])
	if render_time <= first_time:
		return _snapshot_buffer[0]["snap"] as WorldState.TeamSnapshot

	var last_time: float = float(_snapshot_buffer[last_idx]["server_time"])
	if render_time >= last_time:
		return _snapshot_buffer[last_idx]["snap"] as WorldState.TeamSnapshot

	for i in range(last_idx):
		var t0: float = float(_snapshot_buffer[i]["server_time"])
		var t1: float = float(_snapshot_buffer[i + 1]["server_time"])
		if render_time >= t0 and render_time <= t1:
			var alpha: float = clampf((render_time - t0) / maxf(t1 - t0, 1e-5), 0.0, 1.0)
			return _interpolate_pair(
				_snapshot_buffer[i]["snap"] as WorldState.TeamSnapshot,
				_snapshot_buffer[i + 1]["snap"] as WorldState.TeamSnapshot,
				alpha
			)

	return _snapshot_buffer[last_idx]["snap"] as WorldState.TeamSnapshot


func _clone_team_snapshot(src: WorldState.TeamSnapshot) -> WorldState.TeamSnapshot:
	var out := WorldState.TeamSnapshot.new()
	if src == null:
		return out
	out.team_id = src.team_id
	out.tick = src.tick
	out.match_time = src.match_time
	out.match_phase = src.match_phase
	out.winner_team = src.winner_team
	for s_var in src.ships:
		if s_var is Dictionary:
			out.ships.append((s_var as Dictionary).duplicate(true))
	for c_var in src.creeps:
		if c_var is Dictionary:
			out.creeps.append((c_var as Dictionary).duplicate(true))
	for st_var in src.structures:
		if st_var is Dictionary:
			out.structures.append((st_var as Dictionary).duplicate(true))
	for p_var in src.projectiles:
		if p_var is Dictionary:
			out.projectiles.append((p_var as Dictionary).duplicate(true))
	return out


func _interpolate_pair(
	snap0: WorldState.TeamSnapshot,
	snap1: WorldState.TeamSnapshot,
	alpha: float
) -> WorldState.TeamSnapshot:
	var out := WorldState.TeamSnapshot.new()
	out.team_id = snap1.team_id
	out.tick = snap1.tick
	out.match_time = lerpf(snap0.match_time, snap1.match_time, alpha)
	out.match_phase = snap1.match_phase
	out.winner_team = snap1.winner_team

	var ships0_by_id: Dictionary = {}
	for s0_var in snap0.ships:
		if s0_var is Dictionary:
			ships0_by_id[int(s0_var.get("id", -1))] = s0_var

	for s1_var in snap1.ships:
		if not (s1_var is Dictionary):
			continue
		var s1: Dictionary = s1_var
		var s_out: Dictionary = s1.duplicate(true)
		var sid: int = int(s1.get("id", -1))
		if ships0_by_id.has(sid):
			var s0: Dictionary = ships0_by_id[sid]
			var alive0: bool = bool(s0.get("alive", false))
			var alive1: bool = bool(s1.get("alive", false))
			var pos0: Vector2 = s0.get("pos", Vector2.ZERO) as Vector2
			var pos1: Vector2 = s1.get("pos", Vector2.ZERO) as Vector2
			if alive0 and alive1 and pos0.distance_squared_to(pos1) <= TELEPORT_INTERP_BREAK_DIST_SQ:
				s_out["pos"] = pos0.lerp(pos1, alpha)
				s_out["vel"] = (s0.get("vel", Vector2.ZERO) as Vector2).lerp(s1.get("vel", Vector2.ZERO) as Vector2, alpha)
				s_out["heading"] = lerp_angle(float(s0.get("heading", 0.0)), float(s1.get("heading", 0.0)), alpha)
		out.ships.append(s_out)

	var creeps0_by_id: Dictionary = {}
	for c0_var in snap0.creeps:
		if c0_var is Dictionary:
			creeps0_by_id[int(c0_var.get("id", -1))] = c0_var

	for c1_var in snap1.creeps:
		if not (c1_var is Dictionary):
			continue
		var c1: Dictionary = c1_var
		var c_out: Dictionary = c1.duplicate(true)
		var cid: int = int(c1.get("id", -1))
		if creeps0_by_id.has(cid):
			var c0: Dictionary = creeps0_by_id[cid]
			var cpos0: Vector2 = c0.get("pos", Vector2.ZERO) as Vector2
			var cpos1: Vector2 = c1.get("pos", Vector2.ZERO) as Vector2
			if cpos0.distance_squared_to(cpos1) <= TELEPORT_INTERP_BREAK_DIST_SQ:
				c_out["pos"] = cpos0.lerp(cpos1, alpha)
				c_out["heading"] = lerp_angle(float(c0.get("heading", 0.0)), float(c1.get("heading", 0.0)), alpha)
		out.creeps.append(c_out)

	for st_var in snap1.structures:
		if st_var is Dictionary:
			out.structures.append((st_var as Dictionary).duplicate(true))

	for p_var in snap1.projectiles:
		if p_var is Dictionary:
			out.projectiles.append((p_var as Dictionary).duplicate(true))

	return out


func _broadcast_snapshots(world_snap: WorldState.WorldSnapshot) -> void:
	var peers: PackedInt32Array = _multiplayer.get_peers()
	if peers.is_empty():
		return
	for peer_id in peers:
		# Skip peers still handshaking or mid-disconnect to avoid ENet channel errors.
		if not _peer_to_team.has(peer_id):
			continue
		var team_id: int = int(_peer_to_team[peer_id])
		var team_snap: WorldState.TeamSnapshot = _visibility_filter.filter_snapshot(world_snap, team_id)
		var bytes: PackedByteArray = SnapshotCodec.encode_snapshot(team_snap)
		_send_framed(peer_id, CH_SNAPSHOT, MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED, bytes)


func _send_input_packet(cmd: PlayerCommand) -> void:
	var bytes: PackedByteArray = SnapshotCodec.encode_input(cmd)
	_send_framed(1, CH_INPUT, MultiplayerPeer.TRANSFER_MODE_UNRELIABLE, bytes)


func _send_framed(
	target_peer_id: int,
	channel: int,
	mode: MultiplayerPeer.TransferMode,
	payload: PackedByteArray
) -> void:
	if _multiplayer == null or _peer == null:
		return
	if _peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	if target_peer_id > 0:
		var enet_peer: ENetPacketPeer = _peer.get_peer(target_peer_id)
		if enet_peer == null or enet_peer.get_state() != ENetPacketPeer.STATE_CONNECTED:
			return
	var framed := PackedByteArray()
	framed.resize(payload.size() + 1)
	framed[0] = clampi(channel, 0, 255)
	for i in range(payload.size()):
		framed[i + 1] = payload[i]
	_multiplayer.send_bytes(framed, target_peer_id, mode, channel)


func _broadcast_lobby_update() -> void:
	if not _is_host or _multiplayer.get_peers().is_empty():
		return
	var bytes: PackedByteArray = SnapshotCodec.encode_event(SnapshotCodec.EVENT_LOBBY_UPDATE, {
		"match_size": _match_size,
		"fill_bots": _fill_bots,
		"roster": _roster,
	})
	_send_framed(0, CH_CONTROL, MultiplayerPeer.TRANSFER_MODE_RELIABLE, bytes)


func _on_peer_connected(peer_id: int) -> void:
	if not _is_host:
		return

	if _match_active:
		if _peer != null:
			_peer.disconnect_peer(peer_id)
		return

	var existing_idx: int = _find_roster_index_by_peer(peer_id)
	if existing_idx < 0:
		var coral_count: int = 0
		var violet_count: int = 0
		for entry in _roster:
			if int(entry.get("team", GameConstants.TEAM_CORAL)) == GameConstants.TEAM_CORAL:
				coral_count += 1
			else:
				violet_count += 1
		var assigned_team: int = GameConstants.TEAM_VIOLET if violet_count < coral_count else GameConstants.TEAM_CORAL
		var ship_id: int = _next_lobby_ship_id
		_next_lobby_ship_id += 1
		_roster.append({
			"peer_id": peer_id,
			"ship_id": ship_id,
			"team": assigned_team,
			"hull_id": GameConstants.HULL_SLOOP,
			"is_bot": false,
			"is_host": false,
			"display_name": "Captain %d" % peer_id,
		})
		_peer_to_ship[peer_id] = ship_id
		_peer_to_team[peer_id] = assigned_team

	_broadcast_lobby_update()
	lobby_updated.emit(get_roster())


func _on_peer_disconnected(peer_id: int) -> void:
	if not _is_host:
		return

	if _match_active and _sim_world != null and _peer_to_ship.has(peer_id):
		var ship_id: int = int(_peer_to_ship[peer_id])
		var ship: ShipState = _sim_world.world.get_ship_by_id(ship_id) if _sim_world.world != null else null
		if ship != null:
			ship.is_bot = true
			ship.peer_id = 0

	var idx: int = _find_roster_index_by_peer(peer_id)
	if idx >= 0:
		_roster.remove_at(idx)
	_peer_to_ship.erase(peer_id)
	_peer_to_team.erase(peer_id)

	if not _match_active:
		_broadcast_lobby_update()
		lobby_updated.emit(get_roster())


func _on_connected_to_server() -> void:
	_client_connected = true
	_local_peer_id = _multiplayer.get_unique_id()
	var req_bytes: PackedByteArray = SnapshotCodec.encode_event(SnapshotCodec.EVENT_LOBBY_REQUEST, {
		"team": _sanitize_team(int(_pending_client_cfg.get("team", _local_team_id))),
		"hull_id": _sanitize_hull(int(_pending_client_cfg.get("hull_id", GameConstants.HULL_SLOOP))),
		"display_name": String(_pending_client_cfg.get("display_name", "Sailor %d" % _local_peer_id)),
	})
	_send_framed(1, CH_CONTROL, MultiplayerPeer.TRANSFER_MODE_RELIABLE, req_bytes)


func _on_connection_failed() -> void:
	disconnect_session()
	connection_failed.emit("Connection to host failed")


func _on_server_disconnected() -> void:
	disconnect_session()
	connection_failed.emit("Disconnected from host")


func _on_peer_packet(sender_id: int, packet: PackedByteArray) -> void:
	if packet.size() < 2:
		return
	var channel: int = packet[0]
	var payload_bytes: PackedByteArray = packet.slice(1)

	match channel:
		CH_INPUT:
			if _is_host and _match_active and _sim_world != null:
				var cmd: PlayerCommand = SnapshotCodec.decode_input(payload_bytes)
				var ship_id: int = int(_peer_to_ship.get(sender_id, -1))
				if ship_id > 0:
					_sim_world.submit_command(ship_id, cmd)

		CH_SNAPSHOT:
			if not _is_host:
				var snap: WorldState.TeamSnapshot = SnapshotCodec.decode_snapshot(payload_bytes, _local_team_id)
				push_snapshot_to_buffer(snap)
				if snap.match_phase == GameConstants.MATCH_ENDED and _last_match_phase != GameConstants.MATCH_ENDED:
					_last_match_phase = GameConstants.MATCH_ENDED
					match_ended.emit(snap.winner_team)

		CH_COMBAT_EVENTS:
			if not _is_host:
				var ev: Dictionary = SnapshotCodec.decode_event(payload_bytes)
				_queue_remote_event(int(ev.get("kind", 0)), ev.get("payload", {}))

		CH_CONTROL:
			_handle_control_packet(sender_id, payload_bytes)


func _handle_control_packet(sender_id: int, payload_bytes: PackedByteArray) -> void:
	var ev: Dictionary = SnapshotCodec.decode_event(payload_bytes)
	var kind: int = int(ev.get("kind", 0))
	var payload: Dictionary = ev.get("payload", {})

	if _is_host:
		match kind:
			SnapshotCodec.EVENT_SHOP_ACTION:
				if _match_active and _sim_world != null:
					var ship_id: int = int(_peer_to_ship.get(sender_id, -1))
					if ship_id > 0:
						_sim_world.apply_shop_action(
							ship_id,
							int(payload.get("action_type", 0)),
							int(payload.get("slot_idx", 0)),
							int(payload.get("item_id", 0))
						)

			SnapshotCodec.EVENT_LOBBY_REQUEST:
				if not _match_active:
					_apply_lobby_preference(sender_id, payload)
					_broadcast_lobby_update()
					lobby_updated.emit(get_roster())
	else:
		match kind:
			SnapshotCodec.EVENT_LOBBY_UPDATE:
				_match_size = clampi(int(payload.get("match_size", 2)), 2, 3)
				_fill_bots = bool(payload.get("fill_bots", true))
				var raw_roster: Array = payload.get("roster", [])
				_roster.clear()
				for entry_var in raw_roster:
					if entry_var is Dictionary:
						var entry: Dictionary = entry_var
						_roster.append(entry)
						if int(entry.get("peer_id", 0)) == _local_peer_id:
							_local_ship_id = int(entry.get("ship_id", -1))
							_local_team_id = int(entry.get("team", _local_team_id))
				lobby_updated.emit(get_roster())

			SnapshotCodec.EVENT_MATCH_START:
				_match_size = clampi(int(payload.get("match_size", 2)), 2, 3)
				_fill_bots = bool(payload.get("fill_bots", true))
				var players: Array = payload.get("players", [])
				for p_var in players:
					if p_var is Dictionary:
						var p: Dictionary = p_var
						if int(p.get("peer_id", 0)) == _local_peer_id:
							_local_ship_id = int(p.get("id", p.get("ship_id", -1)))
							_local_team_id = int(p.get("team", _local_team_id))
				_snapshot_buffer.clear()
				_latest_server_time = 0.0
				_last_buffered_tick = -1
				_match_active = true
				_last_match_phase = GameConstants.MATCH_PLAYING
				match_started.emit(payload)

			SnapshotCodec.EVENT_MATCH_END:
				var winner_team: int = int(payload.get("winner_team", GameConstants.TEAM_NONE))
				if _last_match_phase != GameConstants.MATCH_ENDED:
					_last_match_phase = GameConstants.MATCH_ENDED
					match_ended.emit(winner_team)

			SnapshotCodec.EVENT_REMATCH_RETURN_LOBBY:
				_match_active = false
				_last_match_phase = GameConstants.MATCH_LOBBY
				_snapshot_buffer.clear()
				_latest_server_time = 0.0
				_last_buffered_tick = -1


func _queue_remote_event(kind: int, payload: Dictionary) -> void:
	match kind:
		SnapshotCodec.EVENT_PROJECTILE_SPAWN:
			(_pending_remote_events["projectile_events"] as Array).append(payload)
		SnapshotCodec.EVENT_COMBAT_DAMAGE:
			(_pending_remote_events["damage_events"] as Array).append(payload)
		SnapshotCodec.EVENT_ABILITY_CAST:
			(_pending_remote_events["ability_events"] as Array).append(payload)


func _flush_pending_remote_events() -> void:
	var p_arr: Array = _pending_remote_events["projectile_events"]
	var d_arr: Array = _pending_remote_events["damage_events"]
	var a_arr: Array = _pending_remote_events["ability_events"]
	if p_arr.is_empty() and d_arr.is_empty() and a_arr.is_empty():
		return
	var batch: Dictionary = {
		"projectile_events": p_arr.duplicate(true),
		"damage_events": d_arr.duplicate(true),
		"ability_events": a_arr.duplicate(true),
	}
	_clear_pending_remote_events()
	remote_events_received.emit(batch)


func _clear_pending_remote_events() -> void:
	(_pending_remote_events["projectile_events"] as Array).clear()
	(_pending_remote_events["damage_events"] as Array).clear()
	(_pending_remote_events["ability_events"] as Array).clear()


func _apply_lobby_preference(peer_id: int, cfg: Dictionary) -> void:
	var idx: int = _find_roster_index_by_peer(peer_id)
	if idx < 0:
		return
	var entry: Dictionary = _roster[idx]
	if cfg.has("team"):
		var new_team: int = _sanitize_team(int(cfg["team"]))
		entry["team"] = new_team
		_peer_to_team[peer_id] = new_team
		if peer_id == _local_peer_id:
			_local_team_id = new_team
	if cfg.has("hull_id"):
		entry["hull_id"] = _sanitize_hull(int(cfg["hull_id"]))
	if cfg.has("display_name"):
		entry["display_name"] = String(cfg["display_name"])


func _find_roster_index_by_peer(peer_id: int) -> int:
	for i in range(_roster.size()):
		if int(_roster[i].get("peer_id", 0)) == peer_id:
			return i
	return -1


func _sanitize_team(team_id: int) -> int:
	if team_id == GameConstants.TEAM_VIOLET:
		return GameConstants.TEAM_VIOLET
	return GameConstants.TEAM_CORAL


func _sanitize_hull(hull_id: int) -> int:
	if hull_id == GameConstants.HULL_BRIG:
		return GameConstants.HULL_BRIG
	return GameConstants.HULL_SLOOP
