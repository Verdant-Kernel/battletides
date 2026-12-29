@tool
class_name ShipState
extends RefCounted
## Pure simulation state for a hero warship (human or bot).

var id: int = 0
var peer_id: int = 0
var team: int = GameConstants.TEAM_CORAL
var hull_id: int = GameConstants.HULL_SLOOP
var slot_idx: int = 0
var is_bot: bool = false
var display_name: String = ""

var pos: Vector2 = Vector2.ZERO
var vel: Vector2 = Vector2.ZERO
var heading: float = 0.0
var radius: float = 2.4

var hp: float = 900.0
var max_hp: float = 900.0
var alive: bool = true
var respawn_t: float = 0.0
var docked: bool = false

var gold: float = float(GameConstants.START_GOLD)
var kills: int = 0
var deaths: int = 0
var assists: int = 0

var weapons: Array[int] = [
	GameConstants.WEAPON_NONE,
	GameConstants.WEAPON_NONE,
	GameConstants.WEAPON_NONE,
	GameConstants.WEAPON_NONE,
]
var weapon_cds: Array[float] = [0.0, 0.0, 0.0, 0.0]

var hull_cd: float = 0.0
var recall_cd: float = 0.0
var recall_channel: float = 0.0

var dash_t: float = 0.0
var dash_dir: Vector2 = Vector2.ZERO
var dash_speed: float = GameConstants.GALE_SURGE_SPEED

var slow_pct: float = 0.0
var slow_t: float = 0.0

var prev_ability_mask: int = 0
var last_damaged_by_hero_or_struct_t: float = -999.0
var last_damager_ship_id: int = 0
var last_damager_time: float = -999.0
var recent_hero_damagers: Dictionary = {}


func _init() -> void:
	apply_hull_stats(GameConstants.HULL_SLOOP, false)


func apply_hull_stats(new_hull_id: int, preserve_hp_ratio: bool = false) -> void:
	## Updates max_hp and collider radius for the given hull archetype.
	## When swapping hulls in Harbor, preserves HP ratio and cancels active dash.
	var old_max: float = maxf(max_hp, 1.0)
	var old_ratio: float = clampf(hp / old_max, 0.0, 1.0)
	var spec: Dictionary = GameConstants.get_hull(new_hull_id)
	hull_id = int(spec.get("id", GameConstants.HULL_SLOOP))
	max_hp = float(spec.get("max_hp", 900.0))
	radius = float(spec.get("radius", 2.4))
	if preserve_hp_ratio:
		hp = clampf(old_ratio * max_hp, 1.0, max_hp)
		dash_t = 0.0
	else:
		hp = max_hp


func get_gold_int() -> int:
	return int(gold)


func get_speed_multiplier() -> float:
	if slow_t > 0.0 and slow_pct > 0.0:
		return clampf(1.0 - slow_pct, 0.1, 1.0)
	return 1.0


func apply_slow(pct: float, duration: float) -> void:
	## Non-stacking highest-percentage slow, adjusted by hull slow-duration passive.
	var hull_spec: Dictionary = GameConstants.get_hull(hull_id)
	var dur_mult: float = float(hull_spec.get("passive_slow_dur_mult", 1.0))
	var effective_dur: float = duration * dur_mult
	if slow_t <= 0.0:
		slow_pct = 0.0
	slow_pct = clampf(maxf(slow_pct, pct), 0.0, 0.9)
	slow_t = maxf(slow_t, effective_dur)


func to_snapshot_dict() -> Dictionary:
	return {
		"id": id,
		"team": team,
		"hull_id": hull_id,
		"is_bot": is_bot,
		"pos": pos,
		"vel": vel,
		"heading": heading,
		"hp": hp,
		"max_hp": max_hp,
		"alive": alive,
		"respawn_t": respawn_t,
		"docked": docked,
		"gold": get_gold_int(),
		"kills": kills,
		"deaths": deaths,
		"assists": assists,
		"weapons": weapons.duplicate(),
		"weapon_cds": weapon_cds.duplicate(),
		"hull_cd": hull_cd,
		"recall_cd": recall_cd,
		"recall_channel": recall_channel,
		"slow_pct": slow_pct,
		"slow_t": slow_t,
	}
