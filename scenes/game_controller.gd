class_name GameController
extends Node
## Orchestrates Lobby <-> Offline / Online Host / Online Client match flow,
## fixed 30 Hz simulation & input sampling, NetSession transport, and snapshot/event UI dispatch.

const HUD_LAYER_SCENE := preload("res://scenes/hud_layer.tscn")

enum RuntimeMode {
	OFFLINE = 0,
	ONLINE_HOST = 1,
	ONLINE_CLIENT = 2,
}

@onready var _arena_view: ArenaView2D = $ArenaView2D
@onready var _camera: CameraFollow2D = $ArenaView2D/CameraFollow2D
@onready var _input_collector: LocalInputCollector = $LocalInputCollector

var _hud_layer: CanvasLayer = null
var _hud_view: HUDView = null
var _harbor_shop_view: HarborShopView = null
var _lobby_view: LobbyView = null
var _net_session: NetSession = null

var _mode: int = RuntimeMode.OFFLINE
var _match_phase: int = GameConstants.MATCH_LOBBY
var _sim_world: SimWorld = null
var _local_ship_id: int = -1
var _accumulator: float = 0.0
var _latest_snapshot: Variant = null
var _last_offline_config: Dictionary = {}
var _online_endpoint_label: String = ""
var _camera_snapped_this_match: bool = false


func _ready() -> void:
	_setup_net_session()
	_setup_hud_layer()
	_enter_lobby_screen()


func _setup_net_session() -> void:
	_net_session = get_node_or_null("NetSession") as NetSession
	if _net_session == null:
		_net_session = NetSession.new()
		_net_session.name = "NetSession"
		add_child(_net_session)

	if not _net_session.lobby_updated.is_connected(_on_net_lobby_updated):
		_net_session.lobby_updated.connect(_on_net_lobby_updated)
	if not _net_session.match_started.is_connected(_on_net_match_started):
		_net_session.match_started.connect(_on_net_match_started)
	if not _net_session.match_ended.is_connected(_on_net_match_ended):
		_net_session.match_ended.connect(_on_net_match_ended)
	if not _net_session.remote_events_received.is_connected(_on_net_remote_events_received):
		_net_session.remote_events_received.connect(_on_net_remote_events_received)
	if not _net_session.connection_failed.is_connected(_on_net_connection_failed):
		_net_session.connection_failed.connect(_on_net_connection_failed)


func _setup_hud_layer() -> void:
	_hud_layer = get_node_or_null("HUDLayer") as CanvasLayer
	if _hud_layer == null and HUD_LAYER_SCENE != null:
		_hud_layer = HUD_LAYER_SCENE.instantiate() as CanvasLayer
		if _hud_layer != null:
			_hud_layer.name = "HUDLayer"
			add_child(_hud_layer)

	if _hud_layer != null:
		_hud_view = _hud_layer.get_node_or_null("HUDView") as HUDView
		_harbor_shop_view = _hud_layer.get_node_or_null("HarborShopView") as HarborShopView
		_lobby_view = _hud_layer.get_node_or_null("LobbyView") as LobbyView

	if _hud_view != null:
		if not _hud_view.restart_requested.is_connected(_on_restart_requested):
			_hud_view.restart_requested.connect(_on_restart_requested)
		if not _hud_view.shop_toggle_requested.is_connected(_on_shop_toggle_requested):
			_hud_view.shop_toggle_requested.connect(_on_shop_toggle_requested)

	if _harbor_shop_view != null:
		if not _harbor_shop_view.shop_action_requested.is_connected(_on_shop_action_requested):
			_harbor_shop_view.shop_action_requested.connect(_on_shop_action_requested)
		if not _harbor_shop_view.shop_closed.is_connected(_on_shop_closed):
			_harbor_shop_view.shop_closed.connect(_on_shop_closed)

	if _lobby_view != null:
		if not _lobby_view.play_offline_requested.is_connected(_on_lobby_play_offline_requested):
			_lobby_view.play_offline_requested.connect(_on_lobby_play_offline_requested)
		if not _lobby_view.host_match_requested.is_connected(_on_lobby_host_match_requested):
			_lobby_view.host_match_requested.connect(_on_lobby_host_match_requested)
		if not _lobby_view.join_match_requested.is_connected(_on_lobby_join_match_requested):
			_lobby_view.join_match_requested.connect(_on_lobby_join_match_requested)
		if not _lobby_view.lobby_config_changed.is_connected(_on_lobby_config_changed):
			_lobby_view.lobby_config_changed.connect(_on_lobby_config_changed)
		if not _lobby_view.start_online_match_requested.is_connected(_on_lobby_start_online_match_requested):
			_lobby_view.start_online_match_requested.connect(_on_lobby_start_online_match_requested)
		if not _lobby_view.disconnect_requested.is_connected(_on_lobby_disconnect_requested):
			_lobby_view.disconnect_requested.connect(_on_lobby_disconnect_requested)
		if not _lobby_view.return_to_lobby_requested.is_connected(_on_return_to_lobby_requested):
			_lobby_view.return_to_lobby_requested.connect(_on_return_to_lobby_requested)


func _enter_lobby_screen(status_msg: String = "", is_error: bool = false) -> void:
	if _net_session != null:
		_net_session.bind_sim_world(null)
		_net_session.disconnect_session()

	_mode = RuntimeMode.OFFLINE
	_match_phase = GameConstants.MATCH_LOBBY
	_sim_world = null
	_local_ship_id = -1
	_accumulator = 0.0
	_online_endpoint_label = ""
	_camera_snapped_this_match = false

	if _harbor_shop_view != null:
		_harbor_shop_view.set_open(false)
	if _hud_view != null:
		_hud_view.reset_for_match()
		_hud_view.visible = false
	if _input_collector != null:
		_input_collector.reset_aim_state()
	if _lobby_view != null:
		_lobby_view.show_setup(status_msg, is_error)

	_render_lobby_backdrop()


func _render_lobby_backdrop() -> void:
	var preview := WorldState.WorldSnapshot.new()
	preview.match_phase = GameConstants.MATCH_LOBBY
	for st in ArenaLayout.get_initial_structures():
		preview.structures.append({
			"id": int(st.get("id", 0)),
			"team": int(st.get("team", GameConstants.TEAM_NONE)),
			"kind": int(st.get("kind", GameConstants.STRUCT_TOWER)),
			"lane": int(st.get("lane", -1)),
			"pos": st.get("pos", Vector2.ZERO),
			"hp": float(st.get("max_hp", GameConstants.TOWER_MAX_HP)),
			"max_hp": float(st.get("max_hp", GameConstants.TOWER_MAX_HP)),
		})
	_latest_snapshot = preview

	if _arena_view != null:
		_arena_view.clear_effects()
		_arena_view.render_snapshot(preview, -1, {}, false)
	if _camera != null:
		_camera.snap_to_arena_center()


func start_offline_match(cfg: Dictionary = {}) -> void:
	## Starts an authoritative local offline match directly from lobby configuration.
	if _net_session != null:
		_net_session.bind_sim_world(null)
		_net_session.disconnect_session()

	_mode = RuntimeMode.OFFLINE
	_match_phase = GameConstants.MATCH_PLAYING
	_last_offline_config = cfg.duplicate(true)

	var match_size: int = clampi(int(cfg.get("match_size", 2)), 2, 3)
	var fill_bots: bool = bool(cfg.get("fill_bots", true))
	var team_id: int = GameConstants.TEAM_VIOLET if int(cfg.get("team", GameConstants.TEAM_CORAL)) == GameConstants.TEAM_VIOLET else GameConstants.TEAM_CORAL
	var hull_id: int = GameConstants.HULL_BRIG if int(cfg.get("hull_id", GameConstants.HULL_SLOOP)) == GameConstants.HULL_BRIG else GameConstants.HULL_SLOOP
	var display_name: String = String(cfg.get("display_name", "Captain"))

	var match_cfg: Dictionary = {
		"match_size": match_size,
		"fill_bots": fill_bots,
		"players": [{
			"id": 1,
			"team": team_id,
			"hull_id": hull_id,
			"is_bot": false,
			"slot_idx": 0,
			"display_name": display_name,
		}],
	}

	_sim_world = SimWorld.new()
	_sim_world.setup_match(match_cfg)

	_accumulator = 0.0
	_latest_snapshot = _sim_world.build_snapshot()
	_local_ship_id = _resolve_local_ship_id(_latest_snapshot)
	_camera_snapped_this_match = true

	if _lobby_view != null:
		_lobby_view.hide_lobby()
	if _hud_view != null:
		_hud_view.reset_for_match()
		_hud_view.set_end_button_text("Play Again")
		_hud_view.visible = true
	if _harbor_shop_view != null:
		_harbor_shop_view.set_open(false)
	if _input_collector != null:
		_input_collector.reset_aim_state()

	if _arena_view != null:
		_arena_view.clear_effects()
		_arena_view.render_snapshot(_latest_snapshot, _local_ship_id, {}, false)

	_sync_ui()
	_snap_camera_to_local_ship()


func start_m1_sandbox() -> void:
	## Legacy helper: initializes an offline match sandbox directly.
	start_offline_match({
		"match_size": 2,
		"fill_bots": false,
		"team": GameConstants.TEAM_CORAL,
		"hull_id": GameConstants.HULL_SLOOP,
		"display_name": "Player Sloop",
	})


func _input(event: InputEvent) -> void:
	if _match_phase != GameConstants.MATCH_PLAYING:
		return
	if _harbor_shop_view == null or not _harbor_shop_view.is_shop_open():
		return
	if event is InputEventKey:
		var kev := event as InputEventKey
		if kev.pressed and not kev.echo:
			match kev.physical_keycode:
				KEY_1:
					_harbor_shop_view.quick_buy_weapon(GameConstants.WEAPON_CANNON)
				KEY_2:
					_harbor_shop_view.quick_buy_weapon(GameConstants.WEAPON_MORTAR)
				KEY_3:
					_harbor_shop_view.quick_buy_weapon(GameConstants.WEAPON_HARPOON)
				KEY_4:
					_harbor_shop_view.quick_buy_weapon(GameConstants.WEAPON_COIL)


func _process(delta: float) -> void:
	var clamped_delta: float = minf(delta, 0.1)

	match _mode:
		RuntimeMode.OFFLINE:
			_process_offline(clamped_delta)
		RuntimeMode.ONLINE_HOST:
			_process_online_host(clamped_delta)
		RuntimeMode.ONLINE_CLIENT:
			_process_online_client(clamped_delta)


func _process_offline(clamped_delta: float) -> void:
	if _match_phase != GameConstants.MATCH_PLAYING or _sim_world == null:
		return

	_handle_shop_inputs()

	_accumulator += clamped_delta
	var local_ship_pos_m: Vector2 = _get_local_ship_pos()
	var stepped: bool = false
	var frame_events: Dictionary = _empty_events()

	while _accumulator >= GameConstants.SIM_DT:
		if _input_collector != null and _local_ship_id > 0:
			var cmd: PlayerCommand = _input_collector.collect_command(local_ship_pos_m, _arena_view)
			_sim_world.submit_command(_local_ship_id, cmd)

		_sim_world.step(GameConstants.SIM_DT)
		_append_events(frame_events, _sim_world.drain_events())
		_accumulator -= GameConstants.SIM_DT
		stepped = true

	if stepped or _latest_snapshot == null:
		_latest_snapshot = _sim_world.build_snapshot()
		if _arena_view != null:
			_arena_view.render_snapshot(_latest_snapshot, _local_ship_id, frame_events, false)
		if int(_latest_snapshot.match_phase) == GameConstants.MATCH_ENDED and _match_phase != GameConstants.MATCH_ENDED:
			_handle_match_ended_transition()
		_sync_ui()

	_update_camera_follow(clamped_delta)


func _process_online_host(clamped_delta: float) -> void:
	if _net_session == null:
		return

	if _match_phase != GameConstants.MATCH_PLAYING or _sim_world == null:
		_net_session.poll_network(clamped_delta)
		return

	_handle_shop_inputs()

	_accumulator += clamped_delta
	var local_ship_pos_m: Vector2 = _get_local_ship_pos()
	var stepped: bool = false
	var frame_events: Dictionary = _empty_events()

	while _accumulator >= GameConstants.SIM_DT:
		if _input_collector != null and _local_ship_id > 0:
			var cmd: PlayerCommand = _input_collector.collect_command(local_ship_pos_m, _arena_view)
			_net_session.send_input(cmd)

		_sim_world.step(GameConstants.SIM_DT)
		var drained: Dictionary = _sim_world.drain_events()
		_net_session.broadcast_events(drained)
		_append_events(frame_events, drained)
		_accumulator -= GameConstants.SIM_DT
		stepped = true

	_net_session.poll_network(clamped_delta)

	if stepped or _latest_snapshot == null:
		_latest_snapshot = _sim_world.build_snapshot()
		if _arena_view != null:
			_arena_view.render_snapshot(_latest_snapshot, _local_ship_id, frame_events, false)
		if int(_latest_snapshot.match_phase) == GameConstants.MATCH_ENDED and _match_phase != GameConstants.MATCH_ENDED:
			_handle_match_ended_transition()
		_sync_ui()

	_update_camera_follow(clamped_delta)


func _process_online_client(clamped_delta: float) -> void:
	if _net_session == null:
		return

	if _match_phase == GameConstants.MATCH_PLAYING:
		_handle_shop_inputs()
		_accumulator += clamped_delta
		var local_ship_pos_m: Vector2 = _get_local_ship_pos()
		while _accumulator >= GameConstants.SIM_DT:
			if _input_collector != null:
				var cmd: PlayerCommand = _input_collector.collect_command(local_ship_pos_m, _arena_view)
				_net_session.send_input(cmd)
			_accumulator -= GameConstants.SIM_DT

	_net_session.poll_network(clamped_delta)

	if _match_phase == GameConstants.MATCH_LOBBY:
		return

	var resolved_id: int = _net_session.get_local_ship_id()
	if resolved_id > 0:
		_local_ship_id = resolved_id

	var interp_snap: WorldState.TeamSnapshot = _net_session.get_interpolated_snapshot()
	if interp_snap != null:
		_latest_snapshot = interp_snap
		if interp_snap.match_phase == GameConstants.MATCH_ENDED and _match_phase != GameConstants.MATCH_ENDED:
			_handle_match_ended_transition()
		if _arena_view != null:
			_arena_view.render_snapshot(_latest_snapshot, _local_ship_id, {}, _mode == RuntimeMode.ONLINE_CLIENT)
		_sync_ui()

		if not _camera_snapped_this_match:
			_snap_camera_to_local_ship()
			_camera_snapped_this_match = true
		else:
			_update_camera_follow(clamped_delta)


func _handle_shop_inputs() -> void:
	if _harbor_shop_view == null:
		return

	if _input_collector != null and _input_collector.is_shop_toggle_just_pressed():
		_on_shop_toggle_requested()

	if not _harbor_shop_view.is_shop_open():
		return

	if Input.is_action_just_pressed("shop_up"):
		_harbor_shop_view.move_focus(0, -1)
	elif Input.is_action_just_pressed("shop_down"):
		_harbor_shop_view.move_focus(0, 1)
	elif Input.is_action_just_pressed("shop_left"):
		_harbor_shop_view.move_focus(-1, 0)
	elif Input.is_action_just_pressed("shop_right"):
		_harbor_shop_view.move_focus(1, 0)

	if Input.is_action_just_pressed("shop_confirm"):
		_harbor_shop_view.confirm_focused()
	elif Input.is_action_just_pressed("shop_cancel"):
		_harbor_shop_view.cancel_or_sell_focused()


func _sync_ui() -> void:
	var shop_open: bool = _harbor_shop_view != null and _harbor_shop_view.is_shop_open()
	if _harbor_shop_view != null:
		_harbor_shop_view.update_from_snapshot(_latest_snapshot, _local_ship_id)
		shop_open = _harbor_shop_view.is_shop_open()
	if _hud_view != null:
		_hud_view.update_from_snapshot(_latest_snapshot, _local_ship_id, shop_open)


func _handle_match_ended_transition() -> void:
	_match_phase = GameConstants.MATCH_ENDED
	if _harbor_shop_view != null:
		_harbor_shop_view.set_open(false)
	if _hud_view != null:
		_hud_view.set_end_button_text("Return to Lobby" if _mode == RuntimeMode.ONLINE_CLIENT else "Play Again")
	if _lobby_view != null:
		_lobby_view.show_end_match_footer()


func _snap_camera_to_local_ship() -> void:
	if _camera == null:
		return
	var local_ship: Dictionary = _find_ship_dict(_latest_snapshot, _local_ship_id)
	if not local_ship.is_empty():
		_camera.update_target(
			local_ship.get("pos", Vector2.ZERO),
			local_ship.get("vel", Vector2.ZERO),
			0.0,
			true
		)
	else:
		_camera.snap_to_arena_center()


func _update_camera_follow(clamped_delta: float) -> void:
	if _camera == null:
		return
	var local_ship: Dictionary = _find_ship_dict(_latest_snapshot, _local_ship_id)
	if not local_ship.is_empty():
		_camera.update_target(
			local_ship.get("pos", Vector2.ZERO),
			local_ship.get("vel", Vector2.ZERO),
			clamped_delta,
			false
		)


# ------------------------------------------------------------------------------
# Lobby & UI Signal Handlers
# ------------------------------------------------------------------------------

func _on_lobby_play_offline_requested(cfg: Dictionary) -> void:
	start_offline_match(cfg)


func _on_lobby_host_match_requested(port: int, cfg: Dictionary) -> void:
	if _net_session == null:
		return
	_mode = RuntimeMode.ONLINE_HOST
	_match_phase = GameConstants.MATCH_LOBBY
	_sim_world = null
	_net_session.bind_sim_world(null)
	_online_endpoint_label = "Port %d" % port

	var err: Error = _net_session.host_match(port, GameConstants.MAX_PLAYERS - 1, cfg)
	if err != OK:
		_mode = RuntimeMode.OFFLINE
		return

	if _lobby_view != null:
		_lobby_view.show_online_lobby(true, _online_endpoint_label, "Hosting on port %d — Ready for captains" % port)
		_lobby_view.update_roster(
			_net_session.get_roster(),
			_net_session.get_local_peer_id(),
			_net_session.get_match_size(),
			_net_session.get_fill_bots()
		)


func _on_lobby_join_match_requested(ip: String, port: int, cfg: Dictionary) -> void:
	if _net_session == null:
		return
	_mode = RuntimeMode.ONLINE_CLIENT
	_match_phase = GameConstants.MATCH_LOBBY
	_sim_world = null
	_net_session.bind_sim_world(null)
	_online_endpoint_label = "%s:%d" % [ip, port]

	var err: Error = _net_session.join_match(ip, port, cfg)
	if err != OK:
		_mode = RuntimeMode.OFFLINE
		return

	if _lobby_view != null:
		_lobby_view.show_online_lobby(false, _online_endpoint_label, "Connecting to %s..." % _online_endpoint_label)


func _on_lobby_config_changed(cfg: Dictionary) -> void:
	if _net_session != null and _net_session.is_online():
		_net_session.request_lobby_update(cfg)


func _on_lobby_start_online_match_requested() -> void:
	if _mode != RuntimeMode.ONLINE_HOST or _net_session == null:
		return
	_sim_world = SimWorld.new()
	_net_session.bind_sim_world(_sim_world)
	_net_session.host_start_match()


func _on_lobby_disconnect_requested() -> void:
	_enter_lobby_screen("Returned to main lobby")


func _on_return_to_lobby_requested() -> void:
	match _mode:
		RuntimeMode.OFFLINE:
			_enter_lobby_screen()
		RuntimeMode.ONLINE_HOST:
			if _net_session != null:
				_match_phase = GameConstants.MATCH_LOBBY
				_sim_world = null
				_net_session.bind_sim_world(null)
				if _harbor_shop_view != null:
					_harbor_shop_view.set_open(false)
				if _hud_view != null:
					_hud_view.visible = false
				_render_lobby_backdrop()
				if _lobby_view != null:
					_lobby_view.show_online_lobby(true, _online_endpoint_label, "Returned to online lobby")
				_net_session.host_return_to_lobby()
			else:
				_enter_lobby_screen()
		RuntimeMode.ONLINE_CLIENT:
			_enter_lobby_screen("Left online match")


func _on_restart_requested() -> void:
	match _mode:
		RuntimeMode.OFFLINE:
			start_offline_match(_last_offline_config)
		RuntimeMode.ONLINE_HOST:
			if _net_session != null:
				_sim_world = SimWorld.new()
				_net_session.bind_sim_world(_sim_world)
				_net_session.host_start_match()
		RuntimeMode.ONLINE_CLIENT:
			_enter_lobby_screen("Disconnected from match")


func _on_shop_toggle_requested() -> void:
	if _harbor_shop_view == null:
		return
	if _harbor_shop_view.is_shop_open():
		_harbor_shop_view.set_open(false)
		_sync_ui()
		return

	if _match_phase != GameConstants.MATCH_PLAYING or _latest_snapshot == null:
		return
	var snap_phase: int = int(_latest_snapshot.match_phase)
	if snap_phase != GameConstants.MATCH_PLAYING:
		return
	var local_ship: Dictionary = _find_ship_dict(_latest_snapshot, _local_ship_id)
	if local_ship.is_empty():
		return
	if bool(local_ship.get("alive", false)) and bool(local_ship.get("docked", false)):
		_harbor_shop_view.set_open(true)
		_sync_ui()


func _on_shop_closed() -> void:
	if _hud_view != null and _latest_snapshot != null:
		_hud_view.update_from_snapshot(_latest_snapshot, _local_ship_id, false)


func _on_shop_action_requested(action_type: int, slot_idx: int, item_id: int) -> void:
	if _match_phase != GameConstants.MATCH_PLAYING:
		return

	match _mode:
		RuntimeMode.OFFLINE:
			if _sim_world == null or _local_ship_id <= 0:
				return
			if _sim_world.apply_shop_action(_local_ship_id, action_type, slot_idx, item_id):
				_latest_snapshot = _sim_world.build_snapshot()
				if _arena_view != null:
					_arena_view.render_snapshot(_latest_snapshot, _local_ship_id, {}, false)
				_sync_ui()
		RuntimeMode.ONLINE_HOST:
			if _net_session == null or _sim_world == null or _local_ship_id <= 0:
				return
			_net_session.send_shop_action(action_type, slot_idx, item_id)
			_latest_snapshot = _sim_world.build_snapshot()
			if _arena_view != null:
				_arena_view.render_snapshot(_latest_snapshot, _local_ship_id, {}, false)
			_sync_ui()
		RuntimeMode.ONLINE_CLIENT:
			if _net_session != null:
				_net_session.send_shop_action(action_type, slot_idx, item_id)


# ------------------------------------------------------------------------------
# NetSession Signal Handlers
# ------------------------------------------------------------------------------

func _on_net_lobby_updated(roster: Array) -> void:
	if _net_session == null or _lobby_view == null:
		return

	# Client automatically returns to online lobby when Host calls host_return_to_lobby().
	if _mode == RuntimeMode.ONLINE_CLIENT and _match_phase != GameConstants.MATCH_LOBBY:
		_match_phase = GameConstants.MATCH_LOBBY
		if _harbor_shop_view != null:
			_harbor_shop_view.set_open(false)
		if _hud_view != null:
			_hud_view.visible = false
		_render_lobby_backdrop()
		_lobby_view.show_online_lobby(false, _online_endpoint_label, "Host returned to lobby")

	_lobby_view.update_roster(
		roster,
		_net_session.get_local_peer_id(),
		_net_session.get_match_size(),
		_net_session.get_fill_bots()
	)
	if _mode == RuntimeMode.ONLINE_CLIENT:
		_lobby_view.set_status("Connected (%d captain(s) in lobby)" % roster.size(), false)
	elif _mode == RuntimeMode.ONLINE_HOST:
		_lobby_view.set_status("Hosting on %s (%d captain(s) in lobby)" % [_online_endpoint_label, roster.size()], false)


func _on_net_match_started(_config: Dictionary) -> void:
	if _net_session == null:
		return

	_match_phase = GameConstants.MATCH_PLAYING
	_accumulator = 0.0
	_camera_snapped_this_match = false
	_local_ship_id = _net_session.get_local_ship_id()

	if _lobby_view != null:
		_lobby_view.hide_lobby()
	if _hud_view != null:
		_hud_view.reset_for_match()
		_hud_view.set_end_button_text("Return to Lobby" if _mode == RuntimeMode.ONLINE_CLIENT else "Play Again")
		_hud_view.visible = true
	if _harbor_shop_view != null:
		_harbor_shop_view.set_open(false)
	if _input_collector != null:
		_input_collector.reset_aim_state()

	if _arena_view != null:
		_arena_view.clear_effects()

	if _mode == RuntimeMode.ONLINE_HOST and _sim_world != null:
		_latest_snapshot = _sim_world.build_snapshot()
		if _local_ship_id <= 0:
			_local_ship_id = _resolve_local_ship_id(_latest_snapshot)
		if _arena_view != null:
			_arena_view.render_snapshot(_latest_snapshot, _local_ship_id, {}, false)
		_sync_ui()
		_snap_camera_to_local_ship()
		_camera_snapped_this_match = true
	else:
		_latest_snapshot = null


func _on_net_match_ended(winner_team: int) -> void:
	if _latest_snapshot != null:
		_latest_snapshot.match_phase = GameConstants.MATCH_ENDED
		_latest_snapshot.winner_team = winner_team
	if _match_phase != GameConstants.MATCH_ENDED:
		_handle_match_ended_transition()
	_sync_ui()


func _on_net_remote_events_received(events: Dictionary) -> void:
	if _mode == RuntimeMode.ONLINE_CLIENT and _arena_view != null:
		_arena_view.ingest_events(events)


func _on_net_connection_failed(reason: String) -> void:
	_enter_lobby_screen(reason, true)


# ------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------

func _empty_events() -> Dictionary:
	return {
		"projectile_events": [],
		"damage_events": [],
		"ability_events": [],
	}


func _append_events(dst: Dictionary, src: Dictionary) -> void:
	if src.is_empty():
		return
	var dst_proj: Array = dst["projectile_events"]
	dst_proj.append_array(src.get("projectile_events", []))
	var dst_dmg: Array = dst["damage_events"]
	dst_dmg.append_array(src.get("damage_events", []))
	var dst_ab: Array = dst["ability_events"]
	dst_ab.append_array(src.get("ability_events", []))


func get_latest_snapshot() -> Variant:
	return _latest_snapshot


func get_local_ship_id() -> int:
	return _local_ship_id


func get_net_session() -> NetSession:
	return _net_session


func get_runtime_mode() -> int:
	return _mode


func get_match_phase() -> int:
	return _match_phase


func _resolve_local_ship_id(snap: Variant) -> int:
	if snap == null:
		return -1
	var ships_arr: Array = snap.ships if not (snap is Dictionary) else snap.get("ships", [])
	if ships_arr.is_empty():
		return -1
	for s in ships_arr:
		if s is Dictionary and not bool(s.get("is_bot", false)):
			return int(s.get("id", -1))
	return int((ships_arr[0] as Dictionary).get("id", -1))


func _find_ship_dict(snap: Variant, ship_id: int) -> Dictionary:
	if snap == null:
		return {}
	var ships_arr: Array = snap.ships if not (snap is Dictionary) else snap.get("ships", [])
	for s in ships_arr:
		if s is Dictionary and int(s.get("id", -1)) == ship_id:
			return s
	return {}


func _get_local_ship_pos() -> Vector2:
	var local_ship: Dictionary = _find_ship_dict(_latest_snapshot, _local_ship_id)
	if local_ship.is_empty():
		return ArenaLayout.CORAL_HARBOR_POS
	return local_ship.get("pos", ArenaLayout.CORAL_HARBOR_POS)
