@tool
class_name LocalInputCollector
extends Node
## Collects Xbox gamepad (primary) and KBM (fallback) controls into PlayerCommand.
## Ensures required InputMap actions exist at runtime for headless/test reliability.

var _seq: int = 0
var _has_mouse_aim: bool = false
var _last_mouse_screen_pos: Vector2 = Vector2.ZERO


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	_ensure_input_actions()


func _input(event: InputEvent) -> void:
	if Engine.is_editor_hint():
		return
	if event is InputEventMouseMotion:
		if not _is_pointer_over_blocking_ui():
			_has_mouse_aim = true
			_last_mouse_screen_pos = event.position
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and not _is_pointer_over_blocking_ui():
			_has_mouse_aim = true
			_last_mouse_screen_pos = mb.position
	elif event is InputEventJoypadMotion:
		var jm := event as InputEventJoypadMotion
		if (jm.axis == JOY_AXIS_RIGHT_X or jm.axis == JOY_AXIS_RIGHT_Y) and absf(jm.axis_value) >= GameConstants.AIM_DEADZONE:
			_has_mouse_aim = false


func reset_aim_state() -> void:
	## Clears latched mouse aim so gamepad/auto-fallback starts cleanly on match transitions.
	_has_mouse_aim = false


func collect_command(local_ship_pos_m: Vector2, arena_view: Node2D = null) -> PlayerCommand:
	## Samples movement, aim, and ability inputs and returns a fresh PlayerCommand.
	var steer_vec: Vector2 = Input.get_vector(
		"move_left",
		"move_right",
		"move_up",
		"move_down",
		GameConstants.STEER_DEADZONE
	).limit_length(1.0)

	var aim_vec: Vector2 = _collect_aim_vec(local_ship_pos_m, arena_view)

	var ability_mask: int = 0
	if _wants_hull_ability():
		ability_mask |= GameConstants.ABILITY_MASK_HULL
	if Input.is_action_pressed("ability_recall"):
		ability_mask |= GameConstants.ABILITY_MASK_RECALL

	_seq += 1
	return PlayerCommand.new(_seq, steer_vec, aim_vec, ability_mask)


func is_shop_toggle_just_pressed() -> bool:
	return Input.is_action_just_pressed("shop_toggle")


func _wants_hull_ability() -> bool:
	if not Input.is_action_pressed("ability_hull"):
		return false
	# Prevent left mouse button UI clicks from accidentally firing hull ability.
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not Input.is_key_pressed(KEY_SPACE):
		if _is_pointer_over_blocking_ui():
			return false
	return true


func _is_pointer_over_blocking_ui() -> bool:
	if not is_inside_tree():
		return false
	var vp: Viewport = get_viewport()
	if vp == null:
		return false
	var hovered: Control = vp.gui_get_hovered_control()
	while hovered != null:
		if hovered.mouse_filter == Control.MOUSE_FILTER_STOP:
			return true
		var parent_node: Node = hovered.get_parent()
		hovered = parent_node as Control
	return false


func _collect_aim_vec(local_ship_pos_m: Vector2, arena_view: Node2D) -> Vector2:
	# Primary: Xbox Gamepad Right Stick
	for dev_id in Input.get_connected_joypads():
		var rx: float = Input.get_joy_axis(dev_id, JOY_AXIS_RIGHT_X)
		var ry: float = Input.get_joy_axis(dev_id, JOY_AXIS_RIGHT_Y)
		var right_stick := Vector2(rx, ry)
		if right_stick.length() >= GameConstants.AIM_DEADZONE:
			return right_stick.limit_length(1.0)

	# Fallback: Mouse cursor offset from ship position when mouse has interacted inside window
	if _has_mouse_aim and is_inside_tree():
		var vp: Viewport = get_viewport()
		if vp != null:
			var mouse_vp: Vector2 = vp.get_mouse_position()
			var visible_rect: Rect2 = vp.get_visible_rect()
			if visible_rect.has_point(mouse_vp):
				var mouse_world_px: Vector2
				if arena_view != null:
					mouse_world_px = arena_view.get_global_mouse_position()
				else:
					mouse_world_px = vp.get_canvas_transform().affine_inverse() * mouse_vp
				var mouse_world_m: Vector2 = mouse_world_px / GameConstants.PIXELS_PER_METER
				# Normalize offset by Tidal Anchor's 10.0 m max cast range so aim_vec in [0, 1]
				# encodes both direction and fractional target distance up to TIDAL_ANCHOR_CAST_RANGE.
				return ((mouse_world_m - local_ship_pos_m) / GameConstants.TIDAL_ANCHOR_CAST_RANGE).limit_length(1.0)

	return Vector2.ZERO


func _ensure_input_actions() -> void:
	_ensure_action("move_up", GameConstants.STEER_DEADZONE)
	_ensure_action("move_down", GameConstants.STEER_DEADZONE)
	_ensure_action("move_left", GameConstants.STEER_DEADZONE)
	_ensure_action("move_right", GameConstants.STEER_DEADZONE)
	_ensure_action("ability_hull", 0.35)
	_ensure_action("ability_recall", 0.35)
	_ensure_action("shop_toggle", 0.5)
	_ensure_action("shop_up", 0.5)
	_ensure_action("shop_down", 0.5)
	_ensure_action("shop_left", 0.5)
	_ensure_action("shop_right", 0.5)
	_ensure_action("shop_confirm", 0.5)
	_ensure_action("shop_cancel", 0.5)

	if InputMap.action_get_events("move_up").is_empty():
		_add_key("move_up", KEY_W)
		_add_key("move_up", KEY_UP)
		_add_joy_axis("move_up", JOY_AXIS_LEFT_Y, -1.0)
	if InputMap.action_get_events("move_down").is_empty():
		_add_key("move_down", KEY_S)
		_add_key("move_down", KEY_DOWN)
		_add_joy_axis("move_down", JOY_AXIS_LEFT_Y, 1.0)
	if InputMap.action_get_events("move_left").is_empty():
		_add_key("move_left", KEY_A)
		_add_key("move_left", KEY_LEFT)
		_add_joy_axis("move_left", JOY_AXIS_LEFT_X, -1.0)
	if InputMap.action_get_events("move_right").is_empty():
		_add_key("move_right", KEY_D)
		_add_key("move_right", KEY_RIGHT)
		_add_joy_axis("move_right", JOY_AXIS_LEFT_X, 1.0)
	if InputMap.action_get_events("ability_hull").is_empty():
		_add_key("ability_hull", KEY_SPACE)
		_add_mouse_button("ability_hull", MOUSE_BUTTON_LEFT)
		_add_joy_button("ability_hull", JOY_BUTTON_RIGHT_SHOULDER)
		_add_joy_axis("ability_hull", JOY_AXIS_TRIGGER_RIGHT, 1.0)
	if InputMap.action_get_events("ability_recall").is_empty():
		_add_key("ability_recall", KEY_R)
		_add_joy_button("ability_recall", JOY_BUTTON_LEFT_SHOULDER)
		_add_joy_axis("ability_recall", JOY_AXIS_TRIGGER_LEFT, 1.0)
	if InputMap.action_get_events("shop_toggle").is_empty():
		_add_key("shop_toggle", KEY_B)
		_add_joy_button("shop_toggle", JOY_BUTTON_Y)
	if InputMap.action_get_events("shop_up").is_empty():
		_add_joy_button("shop_up", JOY_BUTTON_DPAD_UP)
	if InputMap.action_get_events("shop_down").is_empty():
		_add_joy_button("shop_down", JOY_BUTTON_DPAD_DOWN)
	if InputMap.action_get_events("shop_left").is_empty():
		_add_joy_button("shop_left", JOY_BUTTON_DPAD_LEFT)
	if InputMap.action_get_events("shop_right").is_empty():
		_add_joy_button("shop_right", JOY_BUTTON_DPAD_RIGHT)
	if InputMap.action_get_events("shop_confirm").is_empty():
		_add_joy_button("shop_confirm", JOY_BUTTON_A)
	if InputMap.action_get_events("shop_cancel").is_empty():
		_add_joy_button("shop_cancel", JOY_BUTTON_B)


func _ensure_action(action_name: String, deadzone: float) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name, deadzone)


func _add_key(action_name: String, keycode: Key) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = keycode
	InputMap.action_add_event(action_name, ev)


func _add_mouse_button(action_name: String, button_idx: MouseButton) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button_idx
	InputMap.action_add_event(action_name, ev)


func _add_joy_button(action_name: String, button_idx: JoyButton) -> void:
	var ev := InputEventJoypadButton.new()
	ev.button_index = button_idx
	InputMap.action_add_event(action_name, ev)


func _add_joy_axis(action_name: String, axis_idx: JoyAxis, axis_val: float) -> void:
	var ev := InputEventJoypadMotion.new()
	ev.axis = axis_idx
	ev.axis_value = axis_val
	InputMap.action_add_event(action_name, ev)
