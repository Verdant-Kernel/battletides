@tool
class_name LobbyView
extends Control
## Tactile parchment & brass Lobby UI for BATTLETIDES v0.1.
## Supports Offline Match, Host Match (IP), Join Match (IP), connected roster view,
## and an unobtrusive Return to Lobby footer beneath HUDView's Victory/Defeat banner.

signal play_offline_requested(config: Dictionary)
signal host_match_requested(port: int, config: Dictionary)
signal join_match_requested(ip: String, port: int, config: Dictionary)
signal lobby_config_changed(config: Dictionary)
signal start_online_match_requested()
signal disconnect_requested()
signal return_to_lobby_requested()

enum ViewMode {
	HIDDEN = 0,
	SETUP = 1,
	ONLINE_ROSTER = 2,
	END_FOOTER = 3,
}

var _view_mode: int = ViewMode.SETUP
var _is_host_view: bool = false
var _selected_team: int = GameConstants.TEAM_CORAL
var _selected_hull: int = GameConstants.HULL_SLOOP
var _selected_match_size: int = 2
var _fill_bots: bool = true
var _local_peer_id: int = 0
var _latest_roster: Array[Dictionary] = []

var _built: bool = false
var _scrim: ColorRect = null
var _main_panel: PanelContainer = null

# Setup section controls
var _setup_box: VBoxContainer = null
var _name_input: LineEdit = null
var _team_coral_btn: Button = null
var _team_violet_btn: Button = null
var _hull_sloop_btn: Button = null
var _hull_brig_btn: Button = null
var _hull_info_label: Label = null
var _size_2v2_btn: Button = null
var _size_3v3_btn: Button = null
var _fill_bots_check: CheckButton = null
var _play_offline_btn: Button = null
var _host_port_input: LineEdit = null
var _host_match_btn: Button = null
var _join_ip_input: LineEdit = null
var _join_port_input: LineEdit = null
var _join_match_btn: Button = null

# Online Roster section controls
var _roster_box: VBoxContainer = null
var _roster_header_label: Label = null
var _roster_endpoint_label: Label = null
var _roster_team_coral_btn: Button = null
var _roster_team_violet_btn: Button = null
var _roster_hull_sloop_btn: Button = null
var _roster_hull_brig_btn: Button = null
var _roster_size_2v2_btn: Button = null
var _roster_size_3v3_btn: Button = null
var _roster_fill_bots_check: CheckButton = null
var _coral_roster_list: VBoxContainer = null
var _violet_roster_list: VBoxContainer = null
var _start_match_btn: Button = null
var _disconnect_btn: Button = null

var _status_label: Label = null

# End-of-match Return to Lobby footer (non-blocking around HUDView's center banner)
var _end_footer_panel: PanelContainer = null
var _return_to_lobby_btn: Button = null


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui_if_needed()
	_apply_view_mode()


func _build_ui_if_needed() -> void:
	if _built:
		return
	_built = true

	_scrim = ColorRect.new()
	_scrim.name = "LobbyScrim"
	_scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_scrim.color = Color(0.04, 0.14, 0.18, 0.62)
	_scrim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_scrim)

	_main_panel = PanelContainer.new()
	_main_panel.name = "LobbyParchmentPanel"
	_main_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_main_panel.set_anchors_preset(Control.PRESET_CENTER)
	_main_panel.offset_left = -350.0
	_main_panel.offset_right = 350.0
	_main_panel.offset_top = -275.0
	_main_panel.offset_bottom = 275.0
	_main_panel.add_theme_stylebox_override("panel", ParchmentTheme.make_parchment_panel_style(10, 4))
	add_child(_main_panel)

	var root_vbox := VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 10)
	_main_panel.add_child(root_vbox)

	# Title Header
	var title_lbl := Label.new()
	title_lbl.name = "LobbyTitleLabel"
	title_lbl.text = "BATTLETIDES — v0.1"
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.add_theme_color_override("font_color", ParchmentTheme.CARVED_OAK)
	title_lbl.add_theme_font_size_override("font_size", 28)
	root_vbox.add_child(title_lbl)

	var subtitle_lbl := Label.new()
	subtitle_lbl.name = "LobbySubtitleLabel"
	subtitle_lbl.text = "Sunken Isles · Tactical Naval Arena"
	subtitle_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle_lbl.add_theme_color_override("font_color", ParchmentTheme.INK_MUTED)
	subtitle_lbl.add_theme_font_size_override("font_size", 13)
	root_vbox.add_child(subtitle_lbl)

	_build_setup_section(root_vbox)
	_build_roster_section(root_vbox)

	_status_label = Label.new()
	_status_label.name = "StatusLabel"
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.text = ""
	_status_label.add_theme_color_override("font_color", ParchmentTheme.INK_MUTED)
	_status_label.add_theme_font_size_override("font_size", 12)
	root_vbox.add_child(_status_label)

	# End-Match Footer (sits below HUDView's EndMatchBanner without blocking it)
	_end_footer_panel = PanelContainer.new()
	_end_footer_panel.name = "EndMatchLobbyFooter"
	_end_footer_panel.visible = false
	_end_footer_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_end_footer_panel.set_anchors_preset(Control.PRESET_CENTER)
	_end_footer_panel.offset_left = -120.0
	_end_footer_panel.offset_right = 120.0
	_end_footer_panel.offset_top = 132.0
	_end_footer_panel.offset_bottom = 180.0
	_end_footer_panel.add_theme_stylebox_override("panel", ParchmentTheme.make_oak_panel_style(8, 2))
	add_child(_end_footer_panel)

	_return_to_lobby_btn = _make_cta_button("ReturnToLobbyButton", "Return to Lobby")
	_return_to_lobby_btn.custom_minimum_size = Vector2(200.0, 34.0)
	_return_to_lobby_btn.pressed.connect(func() -> void: return_to_lobby_requested.emit())
	_end_footer_panel.add_child(_return_to_lobby_btn)

	_refresh_selection_buttons()


func _build_setup_section(parent: VBoxContainer) -> void:
	_setup_box = VBoxContainer.new()
	_setup_box.name = "SetupContainer"
	_setup_box.add_theme_constant_override("separation", 10)
	parent.add_child(_setup_box)

	# Selection Card (Aged Scroll)
	var cfg_card := PanelContainer.new()
	cfg_card.add_theme_stylebox_override("panel", ParchmentTheme.make_scroll_card_style(false, true))
	_setup_box.add_child(cfg_card)

	var cfg_vbox := VBoxContainer.new()
	cfg_vbox.add_theme_constant_override("separation", 8)
	cfg_card.add_child(cfg_vbox)

	# Captain Name Row
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 8)
	cfg_vbox.add_child(name_row)

	var name_lbl := _make_field_label("Captain Name:", 128.0)
	name_row.add_child(name_lbl)

	_name_input = LineEdit.new()
	_name_input.name = "CaptainNameInput"
	_name_input.text = "Captain"
	_name_input.placeholder_text = "Captain"
	_name_input.max_length = 24
	_name_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_line_edit(_name_input)
	name_row.add_child(_name_input)

	# Team Selection Row
	var team_row := HBoxContainer.new()
	team_row.add_theme_constant_override("separation", 8)
	cfg_vbox.add_child(team_row)
	team_row.add_child(_make_field_label("Faction:", 128.0))

	_team_coral_btn = _make_toggle_button("TeamCoralButton", "Coral Vanguard")
	_team_coral_btn.pressed.connect(func() -> void: _set_selected_team(GameConstants.TEAM_CORAL))
	team_row.add_child(_team_coral_btn)

	_team_violet_btn = _make_toggle_button("TeamVioletButton", "Violet Fleet")
	_team_violet_btn.pressed.connect(func() -> void: _set_selected_team(GameConstants.TEAM_VIOLET))
	team_row.add_child(_team_violet_btn)

	# Starting Hull Selection Row
	var hull_row := HBoxContainer.new()
	hull_row.add_theme_constant_override("separation", 8)
	cfg_vbox.add_child(hull_row)
	hull_row.add_child(_make_field_label("Starting Hull:", 128.0))

	_hull_sloop_btn = _make_toggle_button("HullSloopButton", "Zephyr Sloop")
	_hull_sloop_btn.pressed.connect(func() -> void: _set_selected_hull(GameConstants.HULL_SLOOP))
	hull_row.add_child(_hull_sloop_btn)

	_hull_brig_btn = _make_toggle_button("HullBrigButton", "Ironclad Brig")
	_hull_brig_btn.pressed.connect(func() -> void: _set_selected_hull(GameConstants.HULL_BRIG))
	hull_row.add_child(_hull_brig_btn)

	_hull_info_label = Label.new()
	_hull_info_label.name = "HullInfoLabel"
	_hull_info_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hull_info_label.add_theme_color_override("font_color", ParchmentTheme.INK_MUTED)
	_hull_info_label.add_theme_font_size_override("font_size", 11)
	cfg_vbox.add_child(_hull_info_label)

	# Match Size & Fill Bots Row
	var match_row := HBoxContainer.new()
	match_row.add_theme_constant_override("separation", 8)
	cfg_vbox.add_child(match_row)
	match_row.add_child(_make_field_label("Match Size:", 128.0))

	_size_2v2_btn = _make_toggle_button("MatchSize2v2Button", "2v2")
	_size_2v2_btn.pressed.connect(func() -> void: _set_match_size(2))
	match_row.add_child(_size_2v2_btn)

	_size_3v3_btn = _make_toggle_button("MatchSize3v3Button", "3v3")
	_size_3v3_btn.pressed.connect(func() -> void: _set_match_size(3))
	match_row.add_child(_size_3v3_btn)

	_fill_bots_check = CheckButton.new()
	_fill_bots_check.name = "FillBotsToggle"
	_fill_bots_check.text = "Fill Empty Slots with Bots"
	_fill_bots_check.button_pressed = _fill_bots
	_fill_bots_check.add_theme_color_override("font_color", ParchmentTheme.INK_DARK)
	_fill_bots_check.add_theme_color_override("font_hover_color", ParchmentTheme.INK_DARK)
	_fill_bots_check.add_theme_color_override("font_pressed_color", ParchmentTheme.INK_DARK)
	_fill_bots_check.add_theme_font_size_override("font_size", 12)
	_fill_bots_check.toggled.connect(func(pressed: bool) -> void: _set_fill_bots(pressed))
	cfg_vbox.add_child(_fill_bots_check)

	# Mode Actions Card
	var actions_card := PanelContainer.new()
	actions_card.add_theme_stylebox_override("panel", ParchmentTheme.make_scroll_card_style(false, true))
	_setup_box.add_child(actions_card)

	var actions_vbox := VBoxContainer.new()
	actions_vbox.add_theme_constant_override("separation", 8)
	actions_card.add_child(actions_vbox)

	# Play Offline
	_play_offline_btn = _make_cta_button("PlayOfflineButton", "Play Offline")
	_play_offline_btn.custom_minimum_size = Vector2(0.0, 40.0)
	_play_offline_btn.pressed.connect(func() -> void:
		play_offline_requested.emit(get_selected_config())
	)
	actions_vbox.add_child(_play_offline_btn)

	# Host Match (IP)
	var host_row := HBoxContainer.new()
	host_row.add_theme_constant_override("separation", 8)
	actions_vbox.add_child(host_row)

	var host_port_lbl := _make_field_label("Host Port:", 84.0)
	host_row.add_child(host_port_lbl)

	_host_port_input = LineEdit.new()
	_host_port_input.name = "HostPortInput"
	_host_port_input.text = str(GameConstants.DEFAULT_PORT)
	_host_port_input.placeholder_text = "7777"
	_host_port_input.custom_minimum_size = Vector2(96.0, 0.0)
	_style_line_edit(_host_port_input)
	host_row.add_child(_host_port_input)

	_host_match_btn = _make_cta_button("HostMatchButton", "Host Match (IP)")
	_host_match_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_host_match_btn.pressed.connect(func() -> void:
		var port: int = _parse_port(_host_port_input.text)
		_host_port_input.text = str(port)
		host_match_requested.emit(port, get_selected_config())
	)
	host_row.add_child(_host_match_btn)

	# Join Match (IP)
	var join_row := HBoxContainer.new()
	join_row.add_theme_constant_override("separation", 8)
	actions_vbox.add_child(join_row)

	var ip_lbl := _make_field_label("Join IP:", 84.0)
	join_row.add_child(ip_lbl)

	_join_ip_input = LineEdit.new()
	_join_ip_input.name = "JoinIpInput"
	_join_ip_input.text = "127.0.0.1"
	_join_ip_input.placeholder_text = "127.0.0.1"
	_join_ip_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_line_edit(_join_ip_input)
	join_row.add_child(_join_ip_input)

	_join_port_input = LineEdit.new()
	_join_port_input.name = "JoinPortInput"
	_join_port_input.text = str(GameConstants.DEFAULT_PORT)
	_join_port_input.placeholder_text = "7777"
	_join_port_input.custom_minimum_size = Vector2(82.0, 0.0)
	_style_line_edit(_join_port_input)
	join_row.add_child(_join_port_input)

	_join_match_btn = _make_cta_button("JoinMatchButton", "Join Match (IP)")
	_join_match_btn.custom_minimum_size = Vector2(180.0, 34.0)
	_join_match_btn.pressed.connect(func() -> void:
		var ip_str: String = _join_ip_input.text.strip_edges()
		if ip_str.is_empty():
			ip_str = "127.0.0.1"
			_join_ip_input.text = ip_str
		var port: int = _parse_port(_join_port_input.text)
		_join_port_input.text = str(port)
		join_match_requested.emit(ip_str, port, get_selected_config())
	)
	join_row.add_child(_join_match_btn)


func _build_roster_section(parent: VBoxContainer) -> void:
	_roster_box = VBoxContainer.new()
	_roster_box.name = "RosterContainer"
	_roster_box.visible = false
	_roster_box.add_theme_constant_override("separation", 8)
	parent.add_child(_roster_box)

	var top_bar := HBoxContainer.new()
	top_bar.add_theme_constant_override("separation", 8)
	_roster_box.add_child(top_bar)

	_roster_header_label = Label.new()
	_roster_header_label.name = "RosterHeaderLabel"
	_roster_header_label.text = "ONLINE LOBBY"
	_roster_header_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_roster_header_label.add_theme_color_override("font_color", ParchmentTheme.CARVED_OAK)
	_roster_header_label.add_theme_font_size_override("font_size", 16)
	top_bar.add_child(_roster_header_label)

	_roster_endpoint_label = Label.new()
	_roster_endpoint_label.name = "RosterEndpointLabel"
	_roster_endpoint_label.text = "Port 7777"
	_roster_endpoint_label.add_theme_color_override("font_color", ParchmentTheme.GOLD_TEXT)
	_roster_endpoint_label.add_theme_font_size_override("font_size", 13)
	top_bar.add_child(_roster_endpoint_label)

	# Lobby Preferences Bar
	var pref_card := PanelContainer.new()
	pref_card.add_theme_stylebox_override("panel", ParchmentTheme.make_scroll_card_style(false, true))
	_roster_box.add_child(pref_card)

	var pref_vbox := VBoxContainer.new()
	pref_vbox.add_theme_constant_override("separation", 6)
	pref_card.add_child(pref_vbox)

	var row1 := HBoxContainer.new()
	row1.add_theme_constant_override("separation", 6)
	pref_vbox.add_child(row1)

	_roster_team_coral_btn = _make_toggle_button("RosterTeamCoralButton", "Coral Vanguard")
	_roster_team_coral_btn.pressed.connect(func() -> void: _set_selected_team(GameConstants.TEAM_CORAL, true))
	row1.add_child(_roster_team_coral_btn)

	_roster_team_violet_btn = _make_toggle_button("RosterTeamVioletButton", "Violet Fleet")
	_roster_team_violet_btn.pressed.connect(func() -> void: _set_selected_team(GameConstants.TEAM_VIOLET, true))
	row1.add_child(_roster_team_violet_btn)

	_roster_hull_sloop_btn = _make_toggle_button("RosterHullSloopButton", "Zephyr Sloop")
	_roster_hull_sloop_btn.pressed.connect(func() -> void: _set_selected_hull(GameConstants.HULL_SLOOP, true))
	row1.add_child(_roster_hull_sloop_btn)

	_roster_hull_brig_btn = _make_toggle_button("RosterHullBrigButton", "Ironclad Brig")
	_roster_hull_brig_btn.pressed.connect(func() -> void: _set_selected_hull(GameConstants.HULL_BRIG, true))
	row1.add_child(_roster_hull_brig_btn)

	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 8)
	pref_vbox.add_child(row2)

	_roster_size_2v2_btn = _make_toggle_button("RosterSize2v2Button", "2v2")
	_roster_size_2v2_btn.pressed.connect(func() -> void: _set_match_size(2, true))
	row2.add_child(_roster_size_2v2_btn)

	_roster_size_3v3_btn = _make_toggle_button("RosterSize3v3Button", "3v3")
	_roster_size_3v3_btn.pressed.connect(func() -> void: _set_match_size(3, true))
	row2.add_child(_roster_size_3v3_btn)

	_roster_fill_bots_check = CheckButton.new()
	_roster_fill_bots_check.name = "RosterFillBotsToggle"
	_roster_fill_bots_check.text = "Fill Empty Slots with Bots"
	_roster_fill_bots_check.button_pressed = _fill_bots
	_roster_fill_bots_check.add_theme_color_override("font_color", ParchmentTheme.INK_DARK)
	_roster_fill_bots_check.add_theme_color_override("font_hover_color", ParchmentTheme.INK_DARK)
	_roster_fill_bots_check.add_theme_color_override("font_pressed_color", ParchmentTheme.INK_DARK)
	_roster_fill_bots_check.add_theme_font_size_override("font_size", 12)
	_roster_fill_bots_check.toggled.connect(func(pressed: bool) -> void: _set_fill_bots(pressed, true))
	row2.add_child(_roster_fill_bots_check)

	# Team Columns
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 10)
	_roster_box.add_child(cols)

	var coral_panel := PanelContainer.new()
	coral_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	coral_panel.custom_minimum_size = Vector2(0.0, 175.0)
	coral_panel.add_theme_stylebox_override("panel", ParchmentTheme.make_oak_panel_style(6, 2))
	cols.add_child(coral_panel)

	var coral_outer := VBoxContainer.new()
	coral_outer.add_theme_constant_override("separation", 5)
	coral_panel.add_child(coral_outer)

	var coral_hdr := Label.new()
	coral_hdr.text = "CORAL VANGUARD"
	coral_hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	coral_hdr.add_theme_color_override("font_color", GameConstants.get_team_color(GameConstants.TEAM_CORAL, "accent"))
	coral_hdr.add_theme_font_size_override("font_size", 13)
	coral_outer.add_child(coral_hdr)

	_coral_roster_list = VBoxContainer.new()
	_coral_roster_list.name = "CoralRosterList"
	_coral_roster_list.add_theme_constant_override("separation", 4)
	coral_outer.add_child(_coral_roster_list)

	var violet_panel := PanelContainer.new()
	violet_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	violet_panel.custom_minimum_size = Vector2(0.0, 175.0)
	violet_panel.add_theme_stylebox_override("panel", ParchmentTheme.make_oak_panel_style(6, 2))
	cols.add_child(violet_panel)

	var violet_outer := VBoxContainer.new()
	violet_outer.add_theme_constant_override("separation", 5)
	violet_panel.add_child(violet_outer)

	var violet_hdr := Label.new()
	violet_hdr.text = "VIOLET FLEET"
	violet_hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	violet_hdr.add_theme_color_override("font_color", GameConstants.get_team_color(GameConstants.TEAM_VIOLET, "accent"))
	violet_hdr.add_theme_font_size_override("font_size", 13)
	violet_outer.add_child(violet_hdr)

	_violet_roster_list = VBoxContainer.new()
	_violet_roster_list.name = "VioletRosterList"
	_violet_roster_list.add_theme_constant_override("separation", 4)
	violet_outer.add_child(_violet_roster_list)

	# Bottom Buttons Row
	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 10)
	_roster_box.add_child(btn_row)

	_disconnect_btn = _make_cta_button("DisconnectBackButton", "Disconnect / Back")
	_disconnect_btn.custom_minimum_size = Vector2(180.0, 40.0)
	_disconnect_btn.pressed.connect(func() -> void: disconnect_requested.emit())
	btn_row.add_child(_disconnect_btn)

	_start_match_btn = _make_cta_button("StartMatchButton", "Start Match")
	_start_match_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_start_match_btn.custom_minimum_size = Vector2(0.0, 40.0)
	_start_match_btn.pressed.connect(func() -> void: start_online_match_requested.emit())
	btn_row.add_child(_start_match_btn)


func show_setup(status_msg: String = "", is_error: bool = false) -> void:
	_build_ui_if_needed()
	_is_host_view = false
	_local_peer_id = 0
	_latest_roster.clear()
	_view_mode = ViewMode.SETUP
	_apply_view_mode()
	_refresh_selection_buttons()
	set_status(status_msg, is_error)


func show_online_lobby(is_host: bool, endpoint_text: String = "", status_msg: String = "") -> void:
	_build_ui_if_needed()
	_is_host_view = is_host
	_view_mode = ViewMode.ONLINE_ROSTER
	_roster_header_label.text = "HOSTING MATCH (IP)" if is_host else "CONNECTED TO LOBBY"
	_roster_endpoint_label.text = endpoint_text
	_roster_size_2v2_btn.disabled = not is_host
	_roster_size_3v3_btn.disabled = not is_host
	_roster_fill_bots_check.disabled = not is_host
	_start_match_btn.disabled = not is_host
	_start_match_btn.text = "Start Match" if is_host else "Waiting for Host to Start..."
	_apply_view_mode()
	_refresh_selection_buttons()
	_rebuild_roster_lists()
	set_status(status_msg, false)


func hide_lobby() -> void:
	_build_ui_if_needed()
	_view_mode = ViewMode.HIDDEN
	_apply_view_mode()


func show_end_match_footer() -> void:
	_build_ui_if_needed()
	_view_mode = ViewMode.END_FOOTER
	_apply_view_mode()


func set_status(msg: String, is_error: bool = false) -> void:
	_build_ui_if_needed()
	_status_label.text = msg
	_status_label.add_theme_color_override("font_color", ParchmentTheme.HP_RED if is_error else ParchmentTheme.INK_MUTED)


func update_roster(
	roster: Array,
	local_peer_id: int,
	match_size: int = 2,
	fill_bots: bool = true
) -> void:
	_build_ui_if_needed()
	_local_peer_id = local_peer_id
	_selected_match_size = clampi(match_size, 2, 3)
	_fill_bots = fill_bots

	_latest_roster.clear()
	for entry_var in roster:
		if entry_var is Dictionary:
			var entry: Dictionary = entry_var
			_latest_roster.append(entry.duplicate(true))
			if int(entry.get("peer_id", 0)) == local_peer_id and local_peer_id > 0:
				_selected_team = int(entry.get("team", _selected_team))
				_selected_hull = int(entry.get("hull_id", _selected_hull))

	_refresh_selection_buttons()
	_rebuild_roster_lists()


func get_selected_config() -> Dictionary:
	_build_ui_if_needed()
	var cap_name: String = _name_input.text.strip_edges() if _name_input != null else "Captain"
	if cap_name.is_empty():
		cap_name = "Captain"
	return {
		"team": _selected_team,
		"hull_id": _selected_hull,
		"match_size": _selected_match_size,
		"fill_bots": _fill_bots,
		"display_name": cap_name,
	}


func get_join_ip() -> String:
	_build_ui_if_needed()
	var ip_str: String = _join_ip_input.text.strip_edges()
	return ip_str if not ip_str.is_empty() else "127.0.0.1"


func get_host_port() -> int:
	_build_ui_if_needed()
	return _parse_port(_host_port_input.text)


func get_join_port() -> int:
	_build_ui_if_needed()
	return _parse_port(_join_port_input.text)


func _apply_view_mode() -> void:
	match _view_mode:
		ViewMode.HIDDEN:
			visible = false
			mouse_filter = Control.MOUSE_FILTER_IGNORE
			_scrim.visible = false
			_main_panel.visible = false
			_end_footer_panel.visible = false
		ViewMode.SETUP:
			visible = true
			mouse_filter = Control.MOUSE_FILTER_STOP
			_scrim.visible = true
			_main_panel.visible = true
			_setup_box.visible = true
			_roster_box.visible = false
			_end_footer_panel.visible = false
		ViewMode.ONLINE_ROSTER:
			visible = true
			mouse_filter = Control.MOUSE_FILTER_STOP
			_scrim.visible = true
			_main_panel.visible = true
			_setup_box.visible = false
			_roster_box.visible = true
			_end_footer_panel.visible = false
		ViewMode.END_FOOTER:
			visible = true
			mouse_filter = Control.MOUSE_FILTER_IGNORE
			_scrim.visible = false
			_main_panel.visible = false
			_end_footer_panel.visible = true


func _set_selected_team(team_id: int, emit_lobby_change: bool = false) -> void:
	_selected_team = GameConstants.TEAM_VIOLET if team_id == GameConstants.TEAM_VIOLET else GameConstants.TEAM_CORAL
	_refresh_selection_buttons()
	if emit_lobby_change:
		lobby_config_changed.emit(get_selected_config())


func _set_selected_hull(hull_id: int, emit_lobby_change: bool = false) -> void:
	_selected_hull = GameConstants.HULL_BRIG if hull_id == GameConstants.HULL_BRIG else GameConstants.HULL_SLOOP
	_refresh_selection_buttons()
	if emit_lobby_change:
		lobby_config_changed.emit(get_selected_config())


func _set_match_size(sz: int, emit_lobby_change: bool = false) -> void:
	_selected_match_size = clampi(sz, 2, 3)
	_refresh_selection_buttons()
	if emit_lobby_change:
		lobby_config_changed.emit(get_selected_config())


func _set_fill_bots(enabled: bool, emit_lobby_change: bool = false) -> void:
	_fill_bots = enabled
	_refresh_selection_buttons()
	if emit_lobby_change:
		lobby_config_changed.emit(get_selected_config())


func _refresh_selection_buttons() -> void:
	if not _built:
		return

	_style_toggle_button(_team_coral_btn, _selected_team == GameConstants.TEAM_CORAL)
	_style_toggle_button(_team_violet_btn, _selected_team == GameConstants.TEAM_VIOLET)
	_style_toggle_button(_hull_sloop_btn, _selected_hull == GameConstants.HULL_SLOOP)
	_style_toggle_button(_hull_brig_btn, _selected_hull == GameConstants.HULL_BRIG)
	_style_toggle_button(_size_2v2_btn, _selected_match_size == 2)
	_style_toggle_button(_size_3v3_btn, _selected_match_size == 3)

	_style_toggle_button(_roster_team_coral_btn, _selected_team == GameConstants.TEAM_CORAL)
	_style_toggle_button(_roster_team_violet_btn, _selected_team == GameConstants.TEAM_VIOLET)
	_style_toggle_button(_roster_hull_sloop_btn, _selected_hull == GameConstants.HULL_SLOOP)
	_style_toggle_button(_roster_hull_brig_btn, _selected_hull == GameConstants.HULL_BRIG)
	_style_toggle_button(_roster_size_2v2_btn, _selected_match_size == 2)
	_style_toggle_button(_roster_size_3v3_btn, _selected_match_size == 3)

	if _fill_bots_check.button_pressed != _fill_bots:
		_fill_bots_check.set_pressed_no_signal(_fill_bots)
	if _roster_fill_bots_check.button_pressed != _fill_bots:
		_roster_fill_bots_check.set_pressed_no_signal(_fill_bots)

	var hspec: Dictionary = GameConstants.get_hull(_selected_hull)
	var hname: String = String(hspec.get("name", "Zephyr Sloop"))
	var hp_i: int = roundi(float(hspec.get("max_hp", 900.0)))
	var spd: float = float(hspec.get("top_speed", 13.5))
	var active_name: String = "Gale Surge" if _selected_hull == GameConstants.HULL_SLOOP else "Tidal Anchor"
	var passive_name: String = String(hspec.get("passive_name", ""))
	_hull_info_label.text = "%s: %d HP · %.1f m/s · %s · %s" % [hname, hp_i, spd, active_name, passive_name]


func _rebuild_roster_lists() -> void:
	if not _built:
		return

	_clear_children(_coral_roster_list)
	_clear_children(_violet_roster_list)

	var coral_entries: Array[Dictionary] = []
	var violet_entries: Array[Dictionary] = []
	for entry in _latest_roster:
		if int(entry.get("team", GameConstants.TEAM_CORAL)) == GameConstants.TEAM_VIOLET:
			violet_entries.append(entry)
		else:
			coral_entries.append(entry)

	_populate_team_slots(_coral_roster_list, coral_entries, _selected_match_size, _fill_bots)
	_populate_team_slots(_violet_roster_list, violet_entries, _selected_match_size, _fill_bots)


func _populate_team_slots(
	list_box: VBoxContainer,
	entries: Array[Dictionary],
	slots_per_team: int,
	fill_bots: bool
) -> void:
	var total_rows: int = maxi(slots_per_team, entries.size())
	for i in range(total_rows):
		var slot_panel := PanelContainer.new()
		slot_panel.custom_minimum_size = Vector2(0.0, 34.0)
		list_box.add_child(slot_panel)

		var lbl := Label.new()
		lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lbl.add_theme_font_size_override("font_size", 12)

		if i < entries.size():
			var e: Dictionary = entries[i]
			var pid: int = int(e.get("peer_id", 0))
			var dname: String = String(e.get("display_name", "Captain"))
			var hid: int = int(e.get("hull_id", GameConstants.HULL_SLOOP))
			var hname: String = "Sloop" if hid == GameConstants.HULL_SLOOP else "Brig"
			var tags: Array[String] = []
			if bool(e.get("is_host", false)):
				tags.append("HOST")
			if pid == _local_peer_id and _local_peer_id > 0:
				tags.append("YOU")
			var tag_str: String = (" [%s]" % ", ".join(tags)) if not tags.is_empty() else ""
			lbl.text = "%d. %s%s — %s" % [i + 1, dname, tag_str, hname]
			lbl.add_theme_color_override("font_color", ParchmentTheme.INK_DARK)
			slot_panel.add_theme_stylebox_override("panel", ParchmentTheme.make_scroll_card_style(pid == _local_peer_id and _local_peer_id > 0, true))
		else:
			lbl.text = "%d. %s" % [i + 1, "[Bot Slot — Auto-Fill]" if fill_bots else "[Open Slot]"]
			lbl.add_theme_color_override("font_color", ParchmentTheme.WOOD_TRIM_MUTED)
			slot_panel.add_theme_stylebox_override("panel", ParchmentTheme.make_empty_slot_style(false))

		slot_panel.add_child(lbl)


func _clear_children(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()


func _parse_port(raw_text: String) -> int:
	var trimmed: String = raw_text.strip_edges()
	if not trimmed.is_valid_int():
		return GameConstants.DEFAULT_PORT
	return clampi(int(trimmed), 1024, 65535)


func _make_field_label(text_val: String, min_w: float) -> Label:
	var lbl := Label.new()
	lbl.text = text_val
	lbl.custom_minimum_size = Vector2(min_w, 0.0)
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_color_override("font_color", ParchmentTheme.INK_DARK)
	lbl.add_theme_font_size_override("font_size", 12)
	return lbl


func _make_toggle_button(node_name: String, label_text: String) -> Button:
	var btn := Button.new()
	btn.name = node_name
	btn.text = label_text
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.custom_minimum_size = Vector2(0.0, 32.0)
	btn.add_theme_font_size_override("font_size", 12)
	return btn


func _style_toggle_button(btn: Button, selected: bool) -> void:
	if btn == null:
		return
	if selected:
		btn.add_theme_stylebox_override("normal", ParchmentTheme.make_brass_button_style(ParchmentTheme.CARVED_OAK, ParchmentTheme.BRASS_BRIGHT, 3))
		btn.add_theme_stylebox_override("hover", ParchmentTheme.make_brass_button_style(Color("#52321E"), ParchmentTheme.BRASS_BRIGHT, 3))
		btn.add_theme_stylebox_override("pressed", ParchmentTheme.make_brass_button_style(ParchmentTheme.CARVED_OAK_DARK, ParchmentTheme.BRASS_BRIGHT, 3))
		btn.add_theme_stylebox_override("disabled", ParchmentTheme.make_brass_button_style(ParchmentTheme.CARVED_OAK_SLOT, ParchmentTheme.BRASS_TRIM, 2))
		btn.add_theme_color_override("font_color", ParchmentTheme.BRASS_BRIGHT)
		btn.add_theme_color_override("font_hover_color", ParchmentTheme.BRASS_BRIGHT)
		btn.add_theme_color_override("font_disabled_color", ParchmentTheme.AGED_SCROLL)
	else:
		btn.add_theme_stylebox_override("normal", ParchmentTheme.make_brass_button_style(ParchmentTheme.PARCHMENT, ParchmentTheme.WOOD_TRIM_MUTED, 2))
		btn.add_theme_stylebox_override("hover", ParchmentTheme.make_brass_button_style(ParchmentTheme.AGED_SCROLL_HOVER, ParchmentTheme.BRASS_TRIM, 2))
		btn.add_theme_stylebox_override("pressed", ParchmentTheme.make_brass_button_style(ParchmentTheme.AGED_SCROLL, ParchmentTheme.CARVED_OAK, 2))
		btn.add_theme_stylebox_override("disabled", ParchmentTheme.make_brass_button_style(Color("#D8CBB8"), ParchmentTheme.WOOD_TRIM_MUTED, 1))
		btn.add_theme_color_override("font_color", ParchmentTheme.INK_DARK)
		btn.add_theme_color_override("font_hover_color", ParchmentTheme.INK_DARK)
		btn.add_theme_color_override("font_disabled_color", ParchmentTheme.INK_MUTED)


func _make_cta_button(node_name: String, label_text: String) -> Button:
	var btn := Button.new()
	btn.name = node_name
	btn.text = label_text
	btn.custom_minimum_size = Vector2(0.0, 34.0)
	btn.add_theme_stylebox_override("normal", ParchmentTheme.make_brass_button_style(ParchmentTheme.CARVED_OAK, ParchmentTheme.BRASS_TRIM, 2))
	btn.add_theme_stylebox_override("hover", ParchmentTheme.make_brass_button_style(Color("#52321E"), ParchmentTheme.BRASS_BRIGHT, 2))
	btn.add_theme_stylebox_override("pressed", ParchmentTheme.make_brass_button_style(ParchmentTheme.CARVED_OAK_DARK, ParchmentTheme.BRASS_BRIGHT, 2))
	btn.add_theme_stylebox_override("disabled", ParchmentTheme.make_brass_button_style(ParchmentTheme.CARVED_OAK_SLOT, ParchmentTheme.WOOD_TRIM_MUTED, 1))
	btn.add_theme_color_override("font_color", ParchmentTheme.PARCHMENT)
	btn.add_theme_color_override("font_hover_color", ParchmentTheme.BRASS_BRIGHT)
	btn.add_theme_color_override("font_disabled_color", ParchmentTheme.WOOD_TRIM_MUTED)
	btn.add_theme_font_size_override("font_size", 13)
	return btn


func _style_line_edit(le: LineEdit) -> void:
	var normal_sb := ParchmentTheme.make_brass_button_style(ParchmentTheme.PARCHMENT, ParchmentTheme.CARVED_OAK, 2)
	normal_sb.content_margin_left = 8.0
	normal_sb.content_margin_right = 8.0
	normal_sb.content_margin_top = 4.0
	normal_sb.content_margin_bottom = 4.0
	var focus_sb := ParchmentTheme.make_brass_button_style(Color("#FFF8EE"), ParchmentTheme.BRASS_BRIGHT, 2)
	focus_sb.content_margin_left = 8.0
	focus_sb.content_margin_right = 8.0
	focus_sb.content_margin_top = 4.0
	focus_sb.content_margin_bottom = 4.0
	le.add_theme_stylebox_override("normal", normal_sb)
	le.add_theme_stylebox_override("focus", focus_sb)
	le.add_theme_color_override("font_color", ParchmentTheme.INK_DARK)
	le.add_theme_color_override("font_placeholder_color", ParchmentTheme.INK_MUTED)
	le.add_theme_color_override("caret_color", ParchmentTheme.CARVED_OAK)
	le.add_theme_font_size_override("font_size", 13)
