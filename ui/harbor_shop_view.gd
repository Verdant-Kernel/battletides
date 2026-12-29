@tool
class_name HarborShopView
extends Control
## Non-pausing tactile parchment Harbor Shop drawer.
## Supports Mouse clicks, KBM quick keys (1-4, B), and Xbox D-Pad + A/B navigation.
## Reads strictly snapshot Dictionaries and emits shop_action_requested signals.

signal shop_action_requested(action_type: int, slot_idx: int, item_id: int)
signal shop_closed()

const SHOP_WEAPONS: Array[int] = [
	GameConstants.WEAPON_CANNON,
	GameConstants.WEAPON_MORTAR,
	GameConstants.WEAPON_HARPOON,
	GameConstants.WEAPON_COIL,
]

var _is_open: bool = false
var _focus_row: int = 0 # 0 = Weapon Cards, 1 = Equipped Slots, 2 = Hull Swap
var _focus_col: int = 0

var _local_gold: int = 0
var _local_hull_id: int = GameConstants.HULL_SLOOP
var _local_weapons: Array[int] = [
	GameConstants.WEAPON_NONE,
	GameConstants.WEAPON_NONE,
	GameConstants.WEAPON_NONE,
	GameConstants.WEAPON_NONE,
]
var _local_docked: bool = false
var _local_alive: bool = true

var _panel: PanelContainer = null
var _gold_label: Label = null
var _close_btn: Button = null
var _weapon_buttons: Array[Button] = []
var _slot_buttons: Array[Button] = []
var _hull_swap_btn: Button = null
var _built: bool = false


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui_if_needed()
	visible = _is_open


func _build_ui_if_needed() -> void:
	if _built:
		return
	_built = true

	_panel = PanelContainer.new()
	_panel.name = "HarborShopDrawer"
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	_panel.offset_left = 14.0
	_panel.offset_top = -230.0
	_panel.offset_right = 356.0
	_panel.offset_bottom = 190.0
	_panel.add_theme_stylebox_override("panel", ParchmentTheme.make_parchment_panel_style(8, 3))
	add_child(_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	_panel.add_child(vbox)

	# Header Row
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	vbox.add_child(header)

	var title_lbl := Label.new()
	title_lbl.name = "ShopTitleLabel"
	title_lbl.text = "HARBOR SHOP [B/Y]"
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_lbl.add_theme_color_override("font_color", ParchmentTheme.CARVED_OAK)
	title_lbl.add_theme_font_size_override("font_size", 14)
	header.add_child(title_lbl)

	_gold_label = Label.new()
	_gold_label.name = "ShopGoldLabel"
	_gold_label.text = "300 g"
	_gold_label.add_theme_color_override("font_color", ParchmentTheme.GOLD_TEXT)
	_gold_label.add_theme_font_size_override("font_size", 14)
	header.add_child(_gold_label)

	_close_btn = Button.new()
	_close_btn.name = "ShopCloseButton"
	_close_btn.text = "Close"
	_close_btn.focus_mode = Control.FOCUS_NONE
	_close_btn.add_theme_stylebox_override("normal", ParchmentTheme.make_brass_button_style(ParchmentTheme.CARVED_OAK, ParchmentTheme.BRASS_TRIM, 1))
	_close_btn.add_theme_stylebox_override("hover", ParchmentTheme.make_brass_button_style(Color("#52321E"), ParchmentTheme.BRASS_BRIGHT, 1))
	_close_btn.add_theme_color_override("font_color", ParchmentTheme.PARCHMENT)
	_close_btn.add_theme_font_size_override("font_size", 11)
	_close_btn.pressed.connect(func() -> void:
		set_open(false)
		shop_closed.emit()
	)
	header.add_child(_close_btn)

	# 4 Weapon Cards
	var weapons_header := Label.new()
	weapons_header.text = "ARMAMENTS (Click or Press 1-4)"
	weapons_header.add_theme_color_override("font_color", ParchmentTheme.INK_MUTED)
	weapons_header.add_theme_font_size_override("font_size", 11)
	vbox.add_child(weapons_header)

	for i in range(SHOP_WEAPONS.size()):
		var wid: int = SHOP_WEAPONS[i]
		var wspec: Dictionary = GameConstants.get_weapon(wid)
		var btn := Button.new()
		btn.name = "ShopWeaponCard_%d" % wid
		btn.focus_mode = Control.FOCUS_NONE
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.custom_minimum_size = Vector2(0.0, 44.0)
		btn.text = _format_weapon_card_text(i + 1, wid, wspec)
		btn.add_theme_color_override("font_color", ParchmentTheme.INK_DARK)
		btn.add_theme_color_override("font_hover_color", ParchmentTheme.INK_DARK)
		btn.add_theme_color_override("font_disabled_color", ParchmentTheme.INK_MUTED)
		btn.add_theme_font_size_override("font_size", 11)
		var idx_copy: int = i
		var wid_copy: int = wid
		btn.pressed.connect(func() -> void:
			_focus_row = 0
			_focus_col = idx_copy
			_try_buy_weapon(wid_copy)
		)
		vbox.add_child(btn)
		_weapon_buttons.append(btn)

	# 4 Equipped Slots (Click or D-Pad + B to sell for 75%)
	var slots_header := Label.new()
	slots_header.text = "EQUIPPED SLOTS (Click or [B] Sell 75%)"
	slots_header.add_theme_color_override("font_color", ParchmentTheme.INK_MUTED)
	slots_header.add_theme_font_size_override("font_size", 11)
	vbox.add_child(slots_header)

	var slots_grid := GridContainer.new()
	slots_grid.columns = 2
	slots_grid.add_theme_constant_override("h_separation", 6)
	slots_grid.add_theme_constant_override("v_separation", 6)
	vbox.add_child(slots_grid)

	for s_idx in range(GameConstants.MAX_WEAPON_SLOTS):
		var sbtn := Button.new()
		sbtn.name = "ShopEquippedSlot_%d" % s_idx
		sbtn.focus_mode = Control.FOCUS_NONE
		sbtn.custom_minimum_size = Vector2(150.0, 34.0)
		sbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sbtn.text = "Slot %d: Empty" % (s_idx + 1)
		sbtn.add_theme_font_size_override("font_size", 11)
		var slot_copy: int = s_idx
		sbtn.pressed.connect(func() -> void:
			_focus_row = 1
			_focus_col = slot_copy
			_try_sell_slot(slot_copy)
		)
		slots_grid.add_child(sbtn)
		_slot_buttons.append(sbtn)

	# Free Hull Swap Button
	_hull_swap_btn = Button.new()
	_hull_swap_btn.name = "FreeHullSwapButton"
	_hull_swap_btn.focus_mode = Control.FOCUS_NONE
	_hull_swap_btn.custom_minimum_size = Vector2(0.0, 38.0)
	_hull_swap_btn.text = "Free Hull Swap -> Ironclad Brig"
	_hull_swap_btn.add_theme_color_override("font_color", ParchmentTheme.PARCHMENT)
	_hull_swap_btn.add_theme_color_override("font_hover_color", ParchmentTheme.BRASS_BRIGHT)
	_hull_swap_btn.add_theme_font_size_override("font_size", 12)
	_hull_swap_btn.pressed.connect(func() -> void:
		_focus_row = 2
		_focus_col = 0
		_try_swap_hull()
	)
	vbox.add_child(_hull_swap_btn)

	_refresh_visuals()


func set_open(open_state: bool) -> void:
	_build_ui_if_needed()
	_is_open = open_state
	visible = _is_open
	if _is_open:
		_focus_row = 0
		_focus_col = 0
		_refresh_visuals()


func is_shop_open() -> bool:
	return _is_open


func update_from_snapshot(snapshot: Variant, local_ship_id: int) -> void:
	_build_ui_if_needed()
	if snapshot == null:
		return

	var match_phase: int = GameConstants.MATCH_PLAYING
	var ships_arr: Array = []
	if snapshot is Dictionary:
		match_phase = int(snapshot.get("match_phase", GameConstants.MATCH_PLAYING))
		ships_arr = snapshot.get("ships", [])
	else:
		match_phase = snapshot.match_phase
		ships_arr = snapshot.ships

	var local_ship: Dictionary = {}
	for s_var in ships_arr:
		if s_var is Dictionary and int(s_var.get("id", -1)) == local_ship_id:
			local_ship = s_var
			break

	if local_ship.is_empty():
		if _is_open:
			set_open(false)
			shop_closed.emit()
		return

	_local_gold = int(local_ship.get("gold", 0))
	_local_hull_id = int(local_ship.get("hull_id", GameConstants.HULL_SLOOP))
	_local_docked = bool(local_ship.get("docked", false))
	_local_alive = bool(local_ship.get("alive", true))

	var w_raw: Array = local_ship.get("weapons", [])
	for i in range(GameConstants.MAX_WEAPON_SLOTS):
		_local_weapons[i] = int(w_raw[i]) if i < w_raw.size() else GameConstants.WEAPON_NONE

	# Auto-close if player sails outside Harbor aura, dies, or match ends
	if _is_open and (not _local_docked or not _local_alive or match_phase != GameConstants.MATCH_PLAYING):
		set_open(false)
		shop_closed.emit()
		return

	if _is_open:
		_refresh_visuals()


func move_focus(dx: int, dy: int) -> void:
	if not _is_open:
		return

	if dy != 0:
		if _focus_row == 0:
			var next_card: int = _focus_col + dy
			if next_card > 3:
				_focus_row = 1
				_focus_col = 0
			elif next_card < 0:
				_focus_row = 2
				_focus_col = 0
			else:
				_focus_col = next_card
		elif _focus_row == 1:
			if dy > 0:
				if _focus_col < 2:
					_focus_col += 2
				else:
					_focus_row = 2
					_focus_col = 0
			else:
				if _focus_col >= 2:
					_focus_col -= 2
				else:
					_focus_row = 0
					_focus_col = 3
		else:
			if dy > 0:
				_focus_row = 0
				_focus_col = 0
			else:
				_focus_row = 1
				_focus_col = 2

	if dx != 0 and _focus_row == 1:
		var grid_row: int = _focus_col / 2
		var grid_col: int = _focus_col % 2
		grid_col = posmod(grid_col + dx, 2)
		_focus_col = grid_row * 2 + grid_col

	_refresh_visuals()


func confirm_focused() -> void:
	## Gamepad A: Buy focused weapon into first empty slot, or trigger Free Hull Swap.
	if not _is_open:
		return
	if _focus_row == 0:
		var wid: int = SHOP_WEAPONS[clampi(_focus_col, 0, SHOP_WEAPONS.size() - 1)]
		_try_buy_weapon(wid)
	elif _focus_row == 2:
		_try_swap_hull()


func cancel_or_sell_focused() -> void:
	## Gamepad B: Sell focused occupied slot (75% refund), otherwise close Harbor Shop.
	if not _is_open:
		return
	if _focus_row == 1:
		var slot_idx: int = clampi(_focus_col, 0, GameConstants.MAX_WEAPON_SLOTS - 1)
		if _local_weapons[slot_idx] != GameConstants.WEAPON_NONE:
			_try_sell_slot(slot_idx)
			return
	set_open(false)
	shop_closed.emit()


func quick_buy_weapon(weapon_id: int) -> void:
	if not _is_open:
		return
	_try_buy_weapon(weapon_id)


func _try_buy_weapon(weapon_id: int) -> void:
	if not _local_docked or not _local_alive:
		return
	var empty_slot: int = _find_first_empty_slot()
	if empty_slot < 0:
		return
	var cost: int = int(GameConstants.get_weapon(weapon_id).get("cost", 0))
	if _local_gold < cost:
		return
	shop_action_requested.emit(GameConstants.SHOP_BUY, empty_slot, weapon_id)


func _try_sell_slot(slot_idx: int) -> void:
	if not _local_docked or not _local_alive:
		return
	if slot_idx < 0 or slot_idx >= GameConstants.MAX_WEAPON_SLOTS:
		return
	var wid: int = _local_weapons[slot_idx]
	if wid == GameConstants.WEAPON_NONE:
		return
	shop_action_requested.emit(GameConstants.SHOP_SELL, slot_idx, wid)


func _try_swap_hull() -> void:
	if not _local_docked or not _local_alive:
		return
	var target_hull: int = GameConstants.HULL_BRIG if _local_hull_id == GameConstants.HULL_SLOOP else GameConstants.HULL_SLOOP
	shop_action_requested.emit(GameConstants.SHOP_SWAP_HULL, 0, target_hull)


func _find_first_empty_slot() -> int:
	for i in range(GameConstants.MAX_WEAPON_SLOTS):
		if _local_weapons[i] == GameConstants.WEAPON_NONE:
			return i
	return -1


func _refresh_visuals() -> void:
	if not _built:
		return

	_gold_label.text = "%d g" % _local_gold
	var has_empty_slot: bool = _find_first_empty_slot() >= 0

	for i in range(SHOP_WEAPONS.size()):
		var wid: int = SHOP_WEAPONS[i]
		var wspec: Dictionary = GameConstants.get_weapon(wid)
		var cost: int = int(wspec.get("cost", 0))
		var affordable: bool = (_local_gold >= cost) and has_empty_slot
		var focused: bool = (_focus_row == 0 and _focus_col == i)
		var btn: Button = _weapon_buttons[i]
		btn.text = _format_weapon_card_text(i + 1, wid, wspec)
		var style := ParchmentTheme.make_scroll_card_style(focused, affordable)
		var hover_style := ParchmentTheme.make_scroll_card_style(true, affordable)
		btn.add_theme_stylebox_override("normal", style)
		btn.add_theme_stylebox_override("hover", hover_style)
		btn.add_theme_stylebox_override("pressed", hover_style)
		btn.add_theme_color_override("font_color", ParchmentTheme.INK_DARK if affordable else ParchmentTheme.INK_MUTED)

	for s_idx in range(GameConstants.MAX_WEAPON_SLOTS):
		var wid: int = _local_weapons[s_idx]
		var focused: bool = (_focus_row == 1 and _focus_col == s_idx)
		var sbtn: Button = _slot_buttons[s_idx]
		if wid == GameConstants.WEAPON_NONE:
			sbtn.text = "%d: Empty" % (s_idx + 1)
			var empty_st := ParchmentTheme.make_empty_slot_style(focused)
			sbtn.add_theme_stylebox_override("normal", empty_st)
			sbtn.add_theme_stylebox_override("hover", ParchmentTheme.make_empty_slot_style(true))
			sbtn.add_theme_color_override("font_color", ParchmentTheme.WOOD_TRIM_MUTED)
		else:
			var wname: String = String(GameConstants.get_weapon(wid).get("name", "Weapon"))
			var refund: int = GameConstants.get_weapon_sell_value(wid)
			sbtn.text = "%s\nSell +%dg" % [wname, refund]
			var occ_st := ParchmentTheme.make_scroll_card_style(focused, true)
			sbtn.add_theme_stylebox_override("normal", occ_st)
			sbtn.add_theme_stylebox_override("hover", ParchmentTheme.make_scroll_card_style(true, true))
			sbtn.add_theme_color_override("font_color", ParchmentTheme.INK_DARK)

	var target_hull_name: String = "Ironclad Brig" if _local_hull_id == GameConstants.HULL_SLOOP else "Zephyr Sloop"
	_hull_swap_btn.text = "Free Hull Swap -> %s" % target_hull_name
	var swap_focused: bool = (_focus_row == 2)
	var border_col: Color = ParchmentTheme.BRASS_BRIGHT if swap_focused else ParchmentTheme.BRASS_TRIM
	_hull_swap_btn.add_theme_stylebox_override("normal", ParchmentTheme.make_brass_button_style(ParchmentTheme.CARVED_OAK, border_col, 3 if swap_focused else 2))
	_hull_swap_btn.add_theme_stylebox_override("hover", ParchmentTheme.make_brass_button_style(Color("#52321E"), ParchmentTheme.BRASS_BRIGHT, 3))


func _format_weapon_card_text(hotkey: int, wid: int, wspec: Dictionary) -> String:
	var wname: String = String(wspec.get("name", "Weapon"))
	var cost: int = int(wspec.get("cost", 0))
	var rng: int = roundi(float(wspec.get("range", 0.0)))
	var rof: float = float(wspec.get("rof", 0.0))
	var dmg: int = roundi(float(wspec.get("damage", 0.0)))
	var cover: String = "Arcs Over" if not bool(wspec.get("blocked_by_islands", true)) else ("Primary LOS" if wid == GameConstants.WEAPON_COIL else "Blocked")
	var extra: String = ""
	if wid == GameConstants.WEAPON_HARPOON:
		extra = " +25% Slow"
	elif wid == GameConstants.WEAPON_COIL:
		extra = "+%d Chain" % roundi(float(wspec.get("chain_damage", 45.0)))
	elif wid == GameConstants.WEAPON_MORTAR:
		extra = " AoE"
	return "[%d] %s  —  %dg\n%dm | %.2f/s | %d%s | %s" % [hotkey, wname, cost, rng, rof, dmg, extra, cover]
