@tool
class_name PlayerCommand
extends RefCounted
## Pure per-tick steering, aim, and ability command submitted to SimWorld.

var seq: int = 0
var steer_vec: Vector2 = Vector2.ZERO
var aim_vec: Vector2 = Vector2.ZERO
var ability_mask: int = 0


func _init(
	p_seq: int = 0,
	p_steer: Vector2 = Vector2.ZERO,
	p_aim: Vector2 = Vector2.ZERO,
	p_ability_mask: int = 0
) -> void:
	seq = p_seq
	steer_vec = p_steer.limit_length(1.0)
	aim_vec = p_aim.limit_length(1.0)
	ability_mask = p_ability_mask


func wants_hull_active() -> bool:
	return (ability_mask & GameConstants.ABILITY_MASK_HULL) != 0


func wants_recall() -> bool:
	return (ability_mask & GameConstants.ABILITY_MASK_RECALL) != 0


func duplicate_command() -> PlayerCommand:
	return PlayerCommand.new(seq, steer_vec, aim_vec, ability_mask)


func sanitized() -> PlayerCommand:
	var clamped_steer: Vector2 = steer_vec.limit_length(1.0)
	if clamped_steer.length() < GameConstants.STEER_DEADZONE:
		clamped_steer = Vector2.ZERO
	var clamped_aim: Vector2 = aim_vec.limit_length(1.0)
	if clamped_aim.length() < GameConstants.AIM_DEADZONE:
		clamped_aim = Vector2.ZERO
	return PlayerCommand.new(seq, clamped_steer, clamped_aim, ability_mask)
