class_name CameraFollow2D
extends Camera2D
## Smooth damped tactical camera following the local player ship with subtle velocity look-ahead.

@export var follow_smoothing: float = 8.0
@export var look_ahead_sec: float = 0.25
@export var max_look_ahead_m: float = 4.5
@export var base_zoom: Vector2 = Vector2(0.75, 0.75)

var _target_pos_px: Vector2 = Vector2.ZERO
var _has_target: bool = false


func _ready() -> void:
	zoom = base_zoom
	position_smoothing_enabled = false
	enabled = true

	var margin_px: int = int(4.0 * GameConstants.PIXELS_PER_METER)
	limit_left = -margin_px
	limit_top = -margin_px
	limit_right = int(GameConstants.ARENA_WIDTH * GameConstants.PIXELS_PER_METER) + margin_px
	limit_bottom = int(GameConstants.ARENA_HEIGHT * GameConstants.PIXELS_PER_METER) + margin_px
	limit_smoothed = false


func update_target(ship_pos_m: Vector2, ship_vel_m: Vector2, dt: float, snap: bool = false) -> void:
	## Smoothly tracks the ship position (in meters) plus subtle velocity look-ahead.
	var look_ahead_m: Vector2 = (ship_vel_m * look_ahead_sec).limit_length(max_look_ahead_m)
	_target_pos_px = (ship_pos_m + look_ahead_m) * GameConstants.PIXELS_PER_METER

	if snap or not _has_target:
		global_position = _target_pos_px
		_has_target = true
	else:
		var alpha: float = 1.0 - exp(-follow_smoothing * maxf(dt, 0.0))
		global_position = global_position.lerp(_target_pos_px, alpha)


func snap_to_arena_center() -> void:
	var center_px: Vector2 = Vector2(
		GameConstants.ARENA_WIDTH * 0.5,
		GameConstants.ARENA_HEIGHT * 0.5
	) * GameConstants.PIXELS_PER_METER
	_target_pos_px = center_px
	global_position = center_px
	_has_target = true
