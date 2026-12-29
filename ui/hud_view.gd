@tool
class_name HUDView
extends Control
## Tactile Parchment & Carved Wood in-game HUD, Minimap (260x160 aspect),
## Recall Channel bar, Respawn timer, and Victory/Defeat banner.
## Reads strictly snapshot data; never imports or mutates SimWorld.

signal restart_requested()
signal shop_toggle_requested()


class MinimapCanvas extends Control:
	var _islands: Array[Dictionary] = []
	var _harbors: Dictionary = {}
	var _structures: Array = []
	var _creeps: Array = []
	var _ships: Array = []
	var _local_ship_id: int = -1
	var _lane_north: PackedVector2Array = PackedVector2Array()
	var _lane_south: PackedVector2Array = PackedVector2Array()

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_islands = ArenaLayout.get_islands()
		_harbors = ArenaLayout.get_harbors()
		_lane_north = ArenaLayout.get_lane_waypoints(GameConstants.TEAM_CORAL, GameConstants.LANE_NORTH)
		_lane_south = ArenaLayout.get_lane_waypoints(GameConstants.TEAM_CORAL, GameConstants.LANE_SOUTH)

	func update_data(snap: Variant, local_id: int) -> void:
		_local_ship_id = local_id
		if snap == null:
			_structures = []
			_creeps = []
			_ships = []
		elif snap is Dictionary:
			_structures = snap.get("structures", [])
			_creeps = snap.get("creeps", [])
			_ships = snap.get("ships", [])
		else:
			_structures = snap.structures
			_creeps = snap.creeps
			_ships = snap.ships
		queue_redraw()

	func _draw() -> void:
		var sx: float = size.x / GameConstants.ARENA_WIDTH
		var sy: float = size.y / GameConstants.ARENA_HEIGHT

		# Sunlit deep tactical ocean backdrop
		draw_rect(Rect2(Vector2.ZERO, size), Color("#0E4D59"), true)

		# Subtle lane lines
		_draw_scaled_polyline(_lane_north, sx, sy, Color(1.0, 1.0, 1.0, 0.14), 1.2)
		_draw_scaled_polyline(_lane_south, sx, sy, Color(1.0, 1.0, 1.0, 0.14), 1.2)

		# Harbors
		for team_var in _harbors.keys():
			var tid: int = int(team_var)
			var h: Dictionary = _harbors[tid]
			var pos: Vector2 = h.get("pos", Vector2.ZERO)
			var rad: float = float(h.get("radius", GameConstants.HARBOR_RADIUS))
			var col: Color = GameConstants.get_team_color(tid, "primary")
			var pt := Vector2(pos.x * sx, pos.y * sy)
			draw_circle(pt, rad * sx, Color(col, 0.22))
			draw_arc(pt, rad * sx, 0.0, TAU, 20, Color(col, 0.7), 1.2, true)

		# Islands
		for isl in _islands:
			var kind: String = String(isl.get("kind", "circle"))
			var pos: Vector2 = isl.get("pos", Vector2.ZERO)
			var rad: float = float(isl.get("radius", 7.0))
			if kind == "capsule":
				var half_len: float = float(isl.get("half_len", 6.0))
				var ang: float = float(isl.get("angle", 0.0))
				var pts := _capsule_pts(pos, rad, half_len, ang, sx, sy)
				draw_colored_polygon(pts, Color("#D9B382"))
			else:
				draw_circle(Vector2(pos.x * sx, pos.y * sy), rad * sx, Color("#D9B382"))

		# Structures (Towers & Strongholds)
		for st_var in _structures:
			if not (st_var is Dictionary):
				continue
			var st: Dictionary = st_var
			var hp: float = float(st.get("hp", 0.0))
			var pos: Vector2 = st.get("pos", Vector2.ZERO)
			var pt := Vector2(pos.x * sx, pos.y * sy)
			if hp <= 0.0:
				draw_circle(pt, 3.0, Color("#2A2F35", 0.7))
				continue
			var team: int = int(st.get("team", GameConstants.TEAM_NONE))
			var kind: int = int(st.get("kind", GameConstants.STRUCT_TOWER))
			var col: Color = GameConstants.get_team_color(team, "primary")
			var acc: Color = GameConstants.get_team_color(team, "accent")
			if kind == GameConstants.STRUCT_STRONGHOLD:
				draw_rect(Rect2(pt - Vector2(5.0, 5.0), Vector2(10.0, 10.0)), col, true)
				draw_rect(Rect2(pt - Vector2(5.0, 5.0), Vector2(10.0, 10.0)), acc, false, 1.2)
			else:
				draw_rect(Rect2(pt - Vector2(3.5, 3.5), Vector2(7.0, 7.0)), col, true)
				draw_rect(Rect2(pt - Vector2(3.5, 3.5), Vector2(7.0, 7.0)), Color("#141414"), false, 1.0)

		# Creeps
		for c_var in _creeps:
			if not (c_var is Dictionary):
				continue
			var c: Dictionary = c_var
			if not bool(c.get("alive", true)) or float(c.get("hp", 1.0)) <= 0.0:
				continue
			var pos: Vector2 = c.get("pos", Vector2.ZERO)
			var team: int = int(c.get("team", GameConstants.TEAM_CORAL))
			var col: Color = GameConstants.get_team_color(team, "accent")
			draw_circle(Vector2(pos.x * sx, pos.y * sy), 2.0, col)

		# Hero Ships
		for s_var in _ships:
			if not (s_var is Dictionary):
				continue
			var s: Dictionary = s_var
			var sid: int = int(s.get("id", 0))
			var pos: Vector2 = s.get("pos", Vector2.ZERO)
			var pt := Vector2(pos.x * sx, pos.y * sy)
			var team: int = int(s.get("team", GameConstants.TEAM_CORAL))
			var alive: bool = bool(s.get("alive", true))
			if not alive:
				continue
			var col: Color = GameConstants.get_team_color(team, "primary")
			if sid == _local_ship_id:
				draw_circle(pt, 5.5, Color("#FFFFFF", 0.9))
				draw_circle(pt, 3.8, col)
				draw_arc(pt, 6.2, 0.0, TAU, 16, Color("#FFC107"), 1.3, true)
			else:
				draw_circle(pt, 3.8, col)
				draw_arc(pt, 3.8, 0.0, TAU, 12, Color("#F5EBE0", 0.7), 1.0, true)

	func _draw_scaled_polyline(src: PackedVector2Array, sx: float, sy: float, col: Color, w: float) -> void:
		if src.size() < 2:
			return
		var pts := PackedVector2Array()
		pts.resize(src.size())
		for i in range(src.size()):
			pts[i] = Vector2(src[i].x * sx, src[i].y * sy)
		draw_polyline(pts, col, w, true)

	func _capsule_pts(center: Vector2, rad: float, half_len: float, angle: float, sx: float, sy: float) -> PackedVector2Array:
		var pts := PackedVector2Array()
		var axis: Vector2 = Vector2.from_angle(angle)
		var cap_a: Vector2 = center - axis * half_len
		var cap_b: Vector2 = center + axis * half_len
		var steps: int = 8
		for i in range(steps + 1):
			var a: float = angle - PI * 0.5 + PI * float(i) / float(steps)
			var p: Vector2 = cap_b + Vector2.from_angle(a) * rad
			pts.append(Vector2(p.x * sx, p.y * sy))
		for i in range(steps + 1):
			var a: float = angle + PI * 0.5 + PI * float(i) / float(steps)
			var p: Vector2 = cap_a + Vector2.from_angle(a) * rad
			pts.append(Vector2(p.x * sx, p.y * sy))
		return pts


var _hull_badge_label: Label = null
var _hp_bar: ProgressBar = null
var _hp_label: Label = null

var _weapon_slots: Array[Dictionary] = []
var _hull_ability_ui: Dictionary = {}
var _recall_ability_ui: Dictionary = {}

var _gold_label: Label = null
var _kda_label: Label = null
var _clock_label: Label = null

var _recall_channel_panel: PanelContainer = null
var _recall_channel_bar: ProgressBar = null
var _recall_channel_label: Label = null

var _docked_hint_btn: Button = null
var _respawn_panel: PanelContainer = null
var _respawn_label: Label = null

var _minimap: MinimapCanvas = null

var _end_panel: PanelContainer = null
var _end_title_label: Label = null
var _end_subtitle_label: Label = null
var _end_stats_label: Label = null
var _play_again_btn: Button = null

var _built: bool = false


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui_if_needed()


func _build_ui_if_needed() -> void:
	if _built:
		return
	_built = true

	# 1. Corner Minimap (260 x 160 aspect in top-right corner)
	var minimap_frame := PanelContainer.new()
	minimap_frame.name = "MinimapFrame"
	minimap_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	minimap_frame.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	minimap_frame.offset_left = -284.0
	minimap_frame.offset_top = 14.0
	minimap_frame.offset_right = -14.0
	minimap_frame.offset_bottom = 184.0
	var mm_style := ParchmentTheme.make_oak_panel_style(6, 3)
	mm_style.content_margin_left = 5.0
	mm_style.content_margin_right = 5.0
	mm_style.content_margin_top = 5.0
	mm_style.content_margin_bottom = 5.0
	minimap_frame.add_theme_stylebox_override("panel", mm_style)
	add_child(minimap_frame)

	_minimap = MinimapCanvas.new()
	_minimap.name = "MinimapCanvas"
	_minimap.custom_minimum_size = Vector2(260.0, 160.0)
	minimap_frame.add_child(_minimap)

	# 2. Bottom Carved-Timber HUD Bar
	var bottom_bar := PanelContainer.new()
	bottom_bar.name = "BottomHUDBar"
	bottom_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom_bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom_bar.anchor_left = 0.5
	bottom_bar.anchor_right = 0.5
	bottom_bar.offset_left = -450.0
	bottom_bar.offset_right = 450.0
	bottom_bar.offset_top = -114.0
	bottom_bar.offset_bottom = -12.0
	bottom_bar.add_theme_stylebox_override("panel", ParchmentTheme.make_oak_panel_style(8, 3))
	add_child(bottom_bar)

	var hbox := HBoxContainer.new()
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_theme_constant_override("separation", 12)
	bottom_bar.add_child(hbox)

	# Left column: Hull + Passive badge, HP bar, 4 Weapon Slots
	var left_vbox := VBoxContainer.new()
	left_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_vbox.custom_minimum_size = Vector2(360.0, 0.0)
	left_vbox.add_theme_constant_override("separation", 6)
	hbox.add_child(left_vbox)

	var hull_row := HBoxContainer.new()
	hull_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_vbox.add_child(hull_row)

	_hull_badge_label = Label.new()
	_hull_badge_label.name = "HullBadgeLabel"
	_hull_badge_label.text = "Zephyr Sloop · Swifter Turn"
	_hull_badge_label.add_theme_color_override("font_color", ParchmentTheme.PARCHMENT)
	_hull_badge_label.add_theme_font_size_override("font_size", 13)
	hull_row.add_child(_hull_badge_label)

	var hp_holder := Control.new()
	hp_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hp_holder.custom_minimum_size = Vector2(350.0, 22.0)
	left_vbox.add_child(hp_holder)

	_hp_bar = ProgressBar.new()
	_hp_bar.name = "HullHPBar"
	_hp_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_bar.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_hp_bar.show_percentage = false
	_hp_bar.max_value = 900.0
	_hp_bar.value = 900.0
	_hp_bar.add_theme_stylebox_override("background", ParchmentTheme.make_progress_bg())
	_hp_bar.add_theme_stylebox_override("fill", ParchmentTheme.make_progress_fill(ParchmentTheme.HP_GREEN))
	hp_holder.add_child(_hp_bar)

	_hp_label = Label.new()
	_hp_label.name = "HullHPLabel"
	_hp_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_hp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hp_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hp_label.text = "900 / 900 HP"
	_hp_label.add_theme_color_override("font_color", Color.WHITE)
	_hp_label.add_theme_font_size_override("font_size", 12)
	hp_holder.add_child(_hp_label)

	# 4 Equipped Weapon Slots Row
	var slots_hbox := HBoxContainer.new()
	slots_hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slots_hbox.add_theme_constant_override("separation", 6)
	left_vbox.add_child(slots_hbox)

	for i in range(GameConstants.MAX_WEAPON_SLOTS):
		var slot_panel := PanelContainer.new()
		slot_panel.name = "WeaponSlot_%d" % i
		slot_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot_panel.custom_minimum_size = Vector2(84.0, 36.0)
		slot_panel.add_theme_stylebox_override("panel", ParchmentTheme.make_empty_slot_style(false))
		slots_hbox.add_child(slot_panel)

		var slot_vbox := VBoxContainer.new()
		slot_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot_vbox.add_theme_constant_override("separation", 2)
		slot_panel.add_child(slot_vbox)

		var name_lbl := Label.new()
		name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_lbl.text = "%d: EMPTY" % (i + 1)
		name_lbl.add_theme_color_override("font_color", ParchmentTheme.WOOD_TRIM_MUTED)
		name_lbl.add_theme_font_size_override("font_size", 11)
		slot_vbox.add_child(name_lbl)

		var cd_bar := ProgressBar.new()
		cd_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cd_bar.custom_minimum_size = Vector2(0.0, 6.0)
		cd_bar.show_percentage = false
		cd_bar.max_value = 1.0
		cd_bar.value = 0.0
		cd_bar.add_theme_stylebox_override("background", ParchmentTheme.make_progress_bg())
		cd_bar.add_theme_stylebox_override("fill", ParchmentTheme.make_progress_fill(ParchmentTheme.BRASS_BRIGHT))
		slot_vbox.add_child(cd_bar)

		_weapon_slots.append({
			"panel": slot_panel,
			"label": name_lbl,
			"cd_bar": cd_bar,
		})

	# Center column: Active Abilities (Hull Active & Harbor Recall)
	var ab_hbox := HBoxContainer.new()
	ab_hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ab_hbox.add_theme_constant_override("separation", 10)
	hbox.add_child(ab_hbox)

	_hull_ability_ui = _create_ability_badge("HullAbilityBadge", "GALE SURGE", "SPACE / RT")
	ab_hbox.add_child(_hull_ability_ui["panel"])
	_recall_ability_ui = _create_ability_badge("RecallAbilityBadge", "RECALL", "R / LT")
	ab_hbox.add_child(_recall_ability_ui["panel"])

	# Right column: Parchment Gold Pouch, K/D/A & Match Clock
	var right_panel := PanelContainer.new()
	right_panel.name = "TelemetryParchmentPanel"
	right_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right_panel.custom_minimum_size = Vector2(215.0, 0.0)
	right_panel.add_theme_stylebox_override("panel", ParchmentTheme.make_parchment_panel_style(6, 2))
	hbox.add_child(right_panel)

	var right_vbox := VBoxContainer.new()
	right_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	right_vbox.add_theme_constant_override("separation", 3)
	right_panel.add_child(right_vbox)

	_gold_label = Label.new()
	_gold_label.name = "GoldLabel"
	_gold_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_gold_label.text = "300 g"
	_gold_label.add_theme_color_override("font_color", ParchmentTheme.GOLD_TEXT)
	_gold_label.add_theme_font_size_override("font_size", 20)
	right_vbox.add_child(_gold_label)

	var meta_row := HBoxContainer.new()
	meta_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	meta_row.alignment = BoxContainer.ALIGNMENT_CENTER
	meta_row.add_theme_constant_override("separation", 14)
	right_vbox.add_child(meta_row)

	_kda_label = Label.new()
	_kda_label.name = "KDALabel"
	_kda_label.text = "K/D/A 0/0/0"
	_kda_label.add_theme_color_override("font_color", ParchmentTheme.INK_DARK)
	_kda_label.add_theme_font_size_override("font_size", 12)
	meta_row.add_child(_kda_label)

	_clock_label = Label.new()
	_clock_label.name = "MatchClockLabel"
	_clock_label.text = "00:00"
	_clock_label.add_theme_color_override("font_color", ParchmentTheme.INK_MUTED)
	_clock_label.add_theme_font_size_override("font_size", 12)
	meta_row.add_child(_clock_label)

	# 3. Harbor Recall Channel Bar (centered above bottom HUD)
	_recall_channel_panel = PanelContainer.new()
	_recall_channel_panel.name = "RecallChannelPanel"
	_recall_channel_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_recall_channel_panel.visible = false
	_recall_channel_panel.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_recall_channel_panel.anchor_left = 0.5
	_recall_channel_panel.anchor_right = 0.5
	_recall_channel_panel.offset_left = -160.0
	_recall_channel_panel.offset_right = 160.0
	_recall_channel_panel.offset_top = -170.0
	_recall_channel_panel.offset_bottom = -124.0
	_recall_channel_panel.add_theme_stylebox_override("panel", ParchmentTheme.make_oak_panel_style(6, 2))
	add_child(_recall_channel_panel)

	var rec_vbox := VBoxContainer.new()
	rec_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rec_vbox.add_theme_constant_override("separation", 3)
	_recall_channel_panel.add_child(rec_vbox)

	_recall_channel_label = Label.new()
	_recall_channel_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_recall_channel_label.text = "RECALLING TO HARBOR... 4.0s"
	_recall_channel_label.add_theme_color_override("font_color", ParchmentTheme.PARCHMENT)
	_recall_channel_label.add_theme_font_size_override("font_size", 12)
	rec_vbox.add_child(_recall_channel_label)

	_recall_channel_bar = ProgressBar.new()
	_recall_channel_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_recall_channel_bar.custom_minimum_size = Vector2(280.0, 10.0)
	_recall_channel_bar.show_percentage = false
	_recall_channel_bar.max_value = GameConstants.RECALL_CHANNEL_TIME
	_recall_channel_bar.value = 0.0
	_recall_channel_bar.add_theme_stylebox_override("background", ParchmentTheme.make_progress_bg())
	_recall_channel_bar.add_theme_stylebox_override("fill", ParchmentTheme.make_progress_fill(ParchmentTheme.RECALL_CYAN))
	rec_vbox.add_child(_recall_channel_bar)

	# 4. Docked Shop Hint Button
	_docked_hint_btn = Button.new()
	_docked_hint_btn.name = "ShopToggleButton"
	_docked_hint_btn.focus_mode = Control.FOCUS_NONE
	_docked_hint_btn.visible = false
	_docked_hint_btn.text = "DOCKED IN HARBOR — Open Shop [B / Y]"
	_docked_hint_btn.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_docked_hint_btn.anchor_left = 0.5
	_docked_hint_btn.anchor_right = 0.5
	_docked_hint_btn.offset_left = -165.0
	_docked_hint_btn.offset_right = 165.0
	_docked_hint_btn.offset_top = -156.0
	_docked_hint_btn.offset_bottom = -122.0
	_docked_hint_btn.add_theme_stylebox_override("normal", ParchmentTheme.make_brass_button_style(ParchmentTheme.PARCHMENT, ParchmentTheme.BRASS_TRIM, 2))
	_docked_hint_btn.add_theme_stylebox_override("hover", ParchmentTheme.make_brass_button_style(ParchmentTheme.AGED_SCROLL, ParchmentTheme.BRASS_BRIGHT, 2))
	_docked_hint_btn.add_theme_stylebox_override("pressed", ParchmentTheme.make_brass_button_style(ParchmentTheme.AGED_SCROLL, ParchmentTheme.CARVED_OAK, 2))
	_docked_hint_btn.add_theme_color_override("font_color", ParchmentTheme.INK_DARK)
	_docked_hint_btn.add_theme_color_override("font_hover_color", ParchmentTheme.INK_DARK)
	_docked_hint_btn.add_theme_font_size_override("font_size", 12)
	_docked_hint_btn.pressed.connect(func() -> void: shop_toggle_requested.emit())
	add_child(_docked_hint_btn)

	# 5. Respawn Overlay Timer
	_respawn_panel = PanelContainer.new()
	_respawn_panel.name = "RespawnOverlayPanel"
	_respawn_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_respawn_panel.visible = false
	_respawn_panel.set_anchors_preset(Control.PRESET_CENTER)
	_respawn_panel.offset_left = -160.0
	_respawn_panel.offset_right = 160.0
	_respawn_panel.offset_top = -90.0
	_respawn_panel.offset_bottom = -16.0
	_respawn_panel.add_theme_stylebox_override("panel", ParchmentTheme.make_oak_panel_style(8, 3))
	add_child(_respawn_panel)

	_respawn_label = Label.new()
	_respawn_label.name = "RespawnTimerLabel"
	_respawn_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_respawn_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_respawn_label.text = "SHIP SUNK\nRespawning in 8.0s"
	_respawn_label.add_theme_color_override("font_color", ParchmentTheme.PARCHMENT)
	_respawn_label.add_theme_font_size_override("font_size", 17)
	_respawn_panel.add_child(_respawn_label)

	# 6. Victory / Defeat End-Match Banner Overlay
	_end_panel = PanelContainer.new()
	_end_panel.name = "EndMatchBanner"
	_end_panel.visible = false
	_end_panel.set_anchors_preset(Control.PRESET_CENTER)
	_end_panel.offset_left = -220.0
	_end_panel.offset_right = 220.0
	_end_panel.offset_top = -120.0
	_end_panel.offset_bottom = 120.0
	_end_panel.add_theme_stylebox_override("panel", ParchmentTheme.make_parchment_panel_style(10, 4))
	add_child(_end_panel)

	var end_vbox := VBoxContainer.new()
	end_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	end_vbox.add_theme_constant_override("separation", 10)
	_end_panel.add_child(end_vbox)

	_end_title_label = Label.new()
	_end_title_label.name = "MatchResultTitle"
	_end_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_end_title_label.text = "VICTORY!"
	_end_title_label.add_theme_color_override("font_color", ParchmentTheme.CARVED_OAK)
	_end_title_label.add_theme_font_size_override("font_size", 32)
	end_vbox.add_child(_end_title_label)

	_end_subtitle_label = Label.new()
	_end_subtitle_label.name = "MatchResultSubtitle"
	_end_subtitle_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_end_subtitle_label.text = "Coral Vanguard Stronghold Stands!"
	_end_subtitle_label.add_theme_color_override("font_color", ParchmentTheme.INK_MUTED)
	_end_subtitle_label.add_theme_font_size_override("font_size", 15)
	end_vbox.add_child(_end_subtitle_label)

	_end_stats_label = Label.new()
	_end_stats_label.name = "MatchResultStats"
	_end_stats_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_end_stats_label.text = "Match Time: 00:00  ·  K/D/A: 0/0/0"
	_end_stats_label.add_theme_color_override("font_color", ParchmentTheme.INK_DARK)
	_end_stats_label.add_theme_font_size_override("font_size", 14)
	end_vbox.add_child(_end_stats_label)

	_play_again_btn = Button.new()
	_play_again_btn.name = "PlayAgainButton"
	_play_again_btn.focus_mode = Control.FOCUS_NONE
	_play_again_btn.text = "Play Again"
	_play_again_btn.custom_minimum_size = Vector2(180.0, 42.0)
	_play_again_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_play_again_btn.add_theme_stylebox_override("normal", ParchmentTheme.make_brass_button_style(ParchmentTheme.CARVED_OAK, ParchmentTheme.BRASS_TRIM, 2))
	_play_again_btn.add_theme_stylebox_override("hover", ParchmentTheme.make_brass_button_style(Color("#52321E"), ParchmentTheme.BRASS_BRIGHT, 2))
	_play_again_btn.add_theme_stylebox_override("pressed", ParchmentTheme.make_brass_button_style(ParchmentTheme.CARVED_OAK_DARK, ParchmentTheme.BRASS_BRIGHT, 2))
	_play_again_btn.add_theme_color_override("font_color", ParchmentTheme.PARCHMENT)
	_play_again_btn.add_theme_color_override("font_hover_color", ParchmentTheme.BRASS_BRIGHT)
	_play_again_btn.add_theme_font_size_override("font_size", 16)
	_play_again_btn.pressed.connect(func() -> void: restart_requested.emit())
	end_vbox.add_child(_play_again_btn)


func _create_ability_badge(node_name: String, title_text: String, key_text: String) -> Dictionary:
	var panel := PanelContainer.new()
	panel.name = node_name
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.custom_minimum_size = Vector2(128.0, 82.0)
	panel.add_theme_stylebox_override("panel", ParchmentTheme.make_scroll_card_style(false, true))

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_theme_constant_override("separation", 3)
	panel.add_child(vbox)

	var title_lbl := Label.new()
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.text = title_text
	title_lbl.add_theme_color_override("font_color", ParchmentTheme.INK_DARK)
	title_lbl.add_theme_font_size_override("font_size", 11)
	vbox.add_child(title_lbl)

	var cd_lbl := Label.new()
	cd_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cd_lbl.text = "READY"
	cd_lbl.add_theme_color_override("font_color", ParchmentTheme.HP_GREEN)
	cd_lbl.add_theme_font_size_override("font_size", 14)
	vbox.add_child(cd_lbl)

	var cd_bar := ProgressBar.new()
	cd_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cd_bar.custom_minimum_size = Vector2(106.0, 7.0)
	cd_bar.show_percentage = false
	cd_bar.max_value = 1.0
	cd_bar.value = 0.0
	cd_bar.add_theme_stylebox_override("background", ParchmentTheme.make_progress_bg())
	cd_bar.add_theme_stylebox_override("fill", ParchmentTheme.make_progress_fill(ParchmentTheme.BRASS_TRIM))
	vbox.add_child(cd_bar)

	var key_lbl := Label.new()
	key_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	key_lbl.text = key_text
	key_lbl.add_theme_color_override("font_color", ParchmentTheme.INK_MUTED)
	key_lbl.add_theme_font_size_override("font_size", 10)
	vbox.add_child(key_lbl)

	return {
		"panel": panel,
		"title": title_lbl,
		"cd_label": cd_lbl,
		"cd_bar": cd_bar,
	}


func reset_for_match() -> void:
	_build_ui_if_needed()
	_end_panel.visible = false
	_respawn_panel.visible = false
	_recall_channel_panel.visible = false
	_docked_hint_btn.visible = false
	_hull_badge_label.text = "Zephyr Sloop  ·  Swifter Turn"
	_hull_badge_label.add_theme_color_override("font_color", ParchmentTheme.PARCHMENT)
	_hp_bar.max_value = 900.0
	_hp_bar.value = 900.0
	_hp_label.text = "900 / 900 HP"
	_gold_label.text = "%d g" % GameConstants.START_GOLD
	_kda_label.text = "K/D/A 0/0/0"
	_clock_label.text = "00:00"
	for i in range(_weapon_slots.size()):
		var slot_ui: Dictionary = _weapon_slots[i]
		(slot_ui["panel"] as PanelContainer).add_theme_stylebox_override("panel", ParchmentTheme.make_empty_slot_style(false))
		var lbl: Label = slot_ui["label"]
		lbl.text = "%d: EMPTY" % (i + 1)
		lbl.add_theme_color_override("font_color", ParchmentTheme.WOOD_TRIM_MUTED)
		(slot_ui["cd_bar"] as ProgressBar).value = 0.0
	(_hull_ability_ui["title"] as Label).text = "GALE SURGE"
	_update_ability_badge(_hull_ability_ui, 0.0, GameConstants.GALE_SURGE_CD)
	_update_ability_badge(_recall_ability_ui, 0.0, GameConstants.RECALL_CD)
	if _minimap != null:
		_minimap.update_data(null, -1)


func set_end_button_text(text: String) -> void:
	_build_ui_if_needed()
	if _play_again_btn != null:
		_play_again_btn.text = text


func update_from_snapshot(snapshot: Variant, local_ship_id: int, shop_open: bool = false) -> void:
	_build_ui_if_needed()
	if _minimap != null:
		_minimap.update_data(snapshot, local_ship_id)

	if snapshot == null:
		return

	var match_time: float = 0.0
	var match_phase: int = GameConstants.MATCH_PLAYING
	var winner_team: int = GameConstants.TEAM_NONE
	var ships_arr: Array = []

	if snapshot is Dictionary:
		match_time = float(snapshot.get("match_time", 0.0))
		match_phase = int(snapshot.get("match_phase", GameConstants.MATCH_PLAYING))
		winner_team = int(snapshot.get("winner_team", GameConstants.TEAM_NONE))
		ships_arr = snapshot.get("ships", [])
	else:
		match_time = snapshot.match_time
		match_phase = snapshot.match_phase
		winner_team = snapshot.winner_team
		ships_arr = snapshot.ships

	var total_sec: int = maxi(0, int(match_time))
	var mins: int = total_sec / 60
	var secs: int = total_sec % 60
	var clock_str: String = "%02d:%02d" % [mins, secs]
	_clock_label.text = clock_str

	var local_ship: Dictionary = {}
	for s_var in ships_arr:
		if s_var is Dictionary and int(s_var.get("id", -1)) == local_ship_id:
			local_ship = s_var
			break

	if local_ship.is_empty():
		_respawn_panel.visible = false
		_recall_channel_panel.visible = false
		_docked_hint_btn.visible = false
		_update_end_match_banner(match_phase, winner_team, GameConstants.TEAM_NONE, clock_str, false, 0, 0, 0)
		return

	var team: int = int(local_ship.get("team", GameConstants.TEAM_CORAL))
	var hull_id: int = int(local_ship.get("hull_id", GameConstants.HULL_SLOOP))
	var hull_spec: Dictionary = GameConstants.get_hull(hull_id)
	var hull_name: String = String(hull_spec.get("name", "Zephyr Sloop"))
	var passive_name: String = String(hull_spec.get("passive_name", "Swifter Turn"))
	_hull_badge_label.text = "%s  ·  %s" % [hull_name, passive_name]
	_hull_badge_label.add_theme_color_override("font_color", GameConstants.get_team_color(team, "accent"))

	var hp: float = float(local_ship.get("hp", 0.0))
	var max_hp: float = maxf(float(local_ship.get("max_hp", 1.0)), 1.0)
	_hp_bar.max_value = max_hp
	_hp_bar.value = clampf(hp, 0.0, max_hp)
	_hp_label.text = "%d / %d HP" % [ceili(hp), roundi(max_hp)]

	var gold: int = int(local_ship.get("gold", 0))
	var kills: int = int(local_ship.get("kills", 0))
	var deaths: int = int(local_ship.get("deaths", 0))
	var assists: int = int(local_ship.get("assists", 0))
	_gold_label.text = "%d g" % gold
	_kda_label.text = "K/D/A %d/%d/%d" % [kills, deaths, assists]

	# Weapon slots
	var weapons: Array = local_ship.get("weapons", [])
	var weapon_cds: Array = local_ship.get("weapon_cds", [])
	for i in range(GameConstants.MAX_WEAPON_SLOTS):
		var slot_ui: Dictionary = _weapon_slots[i]
		var wid: int = int(weapons[i]) if i < weapons.size() else GameConstants.WEAPON_NONE
		var cd: float = float(weapon_cds[i]) if i < weapon_cds.size() else 0.0
		var lbl: Label = slot_ui["label"]
		var cd_bar: ProgressBar = slot_ui["cd_bar"]
		var panel: PanelContainer = slot_ui["panel"]
		if wid == GameConstants.WEAPON_NONE:
			panel.add_theme_stylebox_override("panel", ParchmentTheme.make_empty_slot_style(false))
			lbl.text = "%d: EMPTY" % (i + 1)
			lbl.add_theme_color_override("font_color", ParchmentTheme.WOOD_TRIM_MUTED)
			cd_bar.value = 0.0
		else:
			panel.add_theme_stylebox_override("panel", ParchmentTheme.make_scroll_card_style(false, true))
			var wspec: Dictionary = GameConstants.get_weapon(wid)
			var short_name: String = _short_weapon_name(wid)
			var max_cd: float = maxf(float(wspec.get("cooldown", 1.0)), 0.01)
			if cd > 0.05:
				lbl.text = "%s %.1fs" % [short_name, cd]
				cd_bar.max_value = max_cd
				cd_bar.value = clampf(cd, 0.0, max_cd)
			else:
				lbl.text = "%d: %s" % [i + 1, short_name]
				cd_bar.max_value = max_cd
				cd_bar.value = 0.0
			lbl.add_theme_color_override("font_color", ParchmentTheme.INK_DARK)

	# Hull active cooldown
	var hull_cd: float = float(local_ship.get("hull_cd", 0.0))
	var hull_max_cd: float = maxf(float(hull_spec.get("hull_active_cd", 9.0)), 0.01)
	var hull_title: Label = _hull_ability_ui["title"]
	hull_title.text = "GALE SURGE" if hull_id == GameConstants.HULL_SLOOP else "TIDAL ANCHOR"
	_update_ability_badge(_hull_ability_ui, hull_cd, hull_max_cd)

	# Recall cooldown & channel bar
	var recall_cd: float = float(local_ship.get("recall_cd", 0.0))
	var recall_channel: float = float(local_ship.get("recall_channel", 0.0))
	_update_ability_badge(_recall_ability_ui, recall_cd, GameConstants.RECALL_CD)

	var alive: bool = bool(local_ship.get("alive", true))
	var docked: bool = bool(local_ship.get("docked", false))
	var respawn_t: float = float(local_ship.get("respawn_t", 0.0))

	if alive and recall_channel > 0.0 and match_phase == GameConstants.MATCH_PLAYING:
		_recall_channel_panel.visible = true
		_recall_channel_bar.value = clampf(recall_channel, 0.0, GameConstants.RECALL_CHANNEL_TIME)
		var rem: float = maxf(0.0, GameConstants.RECALL_CHANNEL_TIME - recall_channel)
		_recall_channel_label.text = "RECALLING TO HARBOR... %.1fs" % rem
	else:
		_recall_channel_panel.visible = false

	_docked_hint_btn.visible = (
		alive
		and docked
		and not shop_open
		and recall_channel <= 0.0
		and match_phase == GameConstants.MATCH_PLAYING
	)

	if not alive and match_phase == GameConstants.MATCH_PLAYING:
		_respawn_panel.visible = true
		_respawn_label.text = "SHIP SUNK\nRespawning in %.1fs" % maxf(0.0, respawn_t)
	else:
		_respawn_panel.visible = false

	_update_end_match_banner(match_phase, winner_team, team, clock_str, true, kills, deaths, assists)


func _update_end_match_banner(
	match_phase: int,
	winner_team: int,
	local_team: int,
	clock_str: String,
	has_local_ship: bool,
	kills: int,
	deaths: int,
	assists: int
) -> void:
	if match_phase != GameConstants.MATCH_ENDED:
		_end_panel.visible = false
		return

	_end_panel.visible = true
	if winner_team == GameConstants.TEAM_NONE:
		_end_title_label.text = "DRAW!"
		_end_title_label.add_theme_color_override("font_color", ParchmentTheme.GOLD_TEXT)
		_end_subtitle_label.text = "Match Ended in a Draw"
	else:
		var winner_name: String = String(GameConstants.TEAM_NAMES.get(winner_team, "Unknown"))
		_end_subtitle_label.text = "%s Wins!" % winner_name
		if not has_local_ship or local_team == GameConstants.TEAM_NONE:
			_end_title_label.text = "MATCH OVER"
			_end_title_label.add_theme_color_override("font_color", ParchmentTheme.CARVED_OAK)
		else:
			var won: bool = (winner_team == local_team)
			_end_title_label.text = "VICTORY!" if won else "DEFEAT"
			_end_title_label.add_theme_color_override("font_color", ParchmentTheme.HP_GREEN if won else ParchmentTheme.HP_RED)

	if has_local_ship:
		_end_stats_label.text = "Match Time: %s  ·  K/D/A: %d/%d/%d" % [clock_str, kills, deaths, assists]
	else:
		_end_stats_label.text = "Match Time: %s" % clock_str


func _update_ability_badge(ui: Dictionary, cd: float, max_cd: float) -> void:
	var cd_lbl: Label = ui["cd_label"]
	var cd_bar: ProgressBar = ui["cd_bar"]
	cd_bar.max_value = max_cd
	if cd > 0.05:
		cd_lbl.text = "%.1fs" % cd
		cd_lbl.add_theme_color_override("font_color", ParchmentTheme.INK_MUTED)
		cd_bar.value = clampf(cd, 0.0, max_cd)
	else:
		cd_lbl.text = "READY"
		cd_lbl.add_theme_color_override("font_color", ParchmentTheme.HP_GREEN)
		cd_bar.value = 0.0


func _short_weapon_name(weapon_id: int) -> String:
	match weapon_id:
		GameConstants.WEAPON_CANNON:
			return "CANNON"
		GameConstants.WEAPON_MORTAR:
			return "MORTAR"
		GameConstants.WEAPON_HARPOON:
			return "FROST"
		GameConstants.WEAPON_COIL:
			return "COIL"
		_:
			return "EMPTY"
