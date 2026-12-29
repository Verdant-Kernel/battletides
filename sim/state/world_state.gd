@tool
class_name WorldState
extends RefCounted
## Pure authoritative simulation world container plus snapshot and entity state types.


class CreepState extends RefCounted:
	var id: int = 0
	var team: int = GameConstants.TEAM_CORAL
	var lane: int = GameConstants.LANE_NORTH
	var pos: Vector2 = Vector2.ZERO
	var vel: Vector2 = Vector2.ZERO
	var heading: float = 0.0
	var radius: float = GameConstants.CREEP_RADIUS
	var hp: float = GameConstants.CREEP_MAX_HP
	var max_hp: float = GameConstants.CREEP_MAX_HP
	var alive: bool = true
	var weapon_cd: float = 0.0
	var waypoint_idx: int = 1
	var lane_anchor: Vector2 = Vector2.ZERO
	var target_id: int = 0
	var target_kind: int = GameConstants.TARGET_KIND_NONE
	var slow_pct: float = 0.0
	var slow_t: float = 0.0

	func apply_slow(pct: float, duration: float) -> void:
		if slow_t <= 0.0:
			slow_pct = 0.0
		slow_pct = clampf(maxf(slow_pct, pct), 0.0, 0.9)
		slow_t = maxf(slow_t, duration)

	func get_speed_multiplier() -> float:
		if slow_t > 0.0 and slow_pct > 0.0:
			return clampf(1.0 - slow_pct, 0.1, 1.0)
		return 1.0

	func to_snapshot_dict() -> Dictionary:
		return {
			"id": id,
			"team": team,
			"lane": lane,
			"pos": pos,
			"vel": vel,
			"heading": heading,
			"hp": hp,
			"max_hp": max_hp,
		}


class StructureState extends RefCounted:
	var id: int = 0
	var team: int = GameConstants.TEAM_CORAL
	var kind: int = GameConstants.STRUCT_TOWER
	var lane: int = -1
	var pos: Vector2 = Vector2.ZERO
	var radius: float = GameConstants.TOWER_RADIUS
	var hp: float = GameConstants.TOWER_MAX_HP
	var max_hp: float = GameConstants.TOWER_MAX_HP
	var alive: bool = true
	var weapon_cd: float = 0.0

	func to_snapshot_dict() -> Dictionary:
		return {
			"id": id,
			"team": team,
			"kind": kind,
			"lane": lane,
			"pos": pos,
			"hp": hp,
			"max_hp": max_hp,
		}


class ProjectileState extends RefCounted:
	var id: int = 0
	var team: int = GameConstants.TEAM_CORAL
	var source_ship_id: int = 0
	var attacker_kind: int = GameConstants.ATTACKER_HERO
	var weapon_id: int = GameConstants.WEAPON_CANNON
	var proj_kind: int = GameConstants.WEAPON_CANNON
	var origin_pos: Vector2 = Vector2.ZERO
	var pos: Vector2 = Vector2.ZERO
	var prev_pos: Vector2 = Vector2.ZERO
	var vel: Vector2 = Vector2.ZERO
	var target_pos: Vector2 = Vector2.ZERO
	var target_id: int = 0
	var target_kind: int = GameConstants.TARGET_KIND_NONE
	var flight_t: float = 0.0
	var duration_t: float = 0.0
	var damage: float = 0.0
	var radius: float = 0.3
	var aoe_radius: float = 0.0
	var slow_pct: float = 0.0
	var slow_duration: float = 0.0
	var blocked_by_islands: bool = true
	var is_lobbed: bool = false
	var alive: bool = true

	func to_snapshot_dict() -> Dictionary:
		return {
			"id": id,
			"team": team,
			"weapon_id": weapon_id,
			"pos": pos,
			"target_pos": target_pos,
			"flight_t": flight_t,
			"duration_t": duration_t,
			"radius": aoe_radius if is_lobbed else radius,
		}


class WorldSnapshot extends RefCounted:
	var tick: int = 0
	var match_time: float = 0.0
	var match_phase: int = GameConstants.MATCH_LOBBY
	var winner_team: int = GameConstants.TEAM_NONE
	var ships: Array[Dictionary] = []
	var creeps: Array[Dictionary] = []
	var structures: Array[Dictionary] = []
	var projectiles: Array[Dictionary] = []


class TeamSnapshot extends RefCounted:
	var team_id: int = GameConstants.TEAM_NONE
	var tick: int = 0
	var match_time: float = 0.0
	var match_phase: int = GameConstants.MATCH_LOBBY
	var winner_team: int = GameConstants.TEAM_NONE
	var ships: Array[Dictionary] = []
	var creeps: Array[Dictionary] = []
	var structures: Array[Dictionary] = []
	var projectiles: Array[Dictionary] = []

	static func from_full_world(world_or_snap: Variant, p_team_id: int) -> TeamSnapshot:
		var snap := TeamSnapshot.new()
		snap.team_id = p_team_id
		if world_or_snap == null:
			return snap
		var src: WorldSnapshot
		if world_or_snap is WorldSnapshot:
			src = world_or_snap
		elif world_or_snap is WorldState:
			src = (world_or_snap as WorldState).build_snapshot()
		else:
			return snap

		snap.tick = src.tick
		snap.match_time = src.match_time
		snap.match_phase = src.match_phase
		snap.winner_team = src.winner_team
		for s in src.ships:
			snap.ships.append(s.duplicate(true))
		for c in src.creeps:
			snap.creeps.append(c.duplicate(true))
		for st in src.structures:
			snap.structures.append(st.duplicate(true))
		for p in src.projectiles:
			snap.projectiles.append(p.duplicate(true))
		return snap


var tick: int = 0
var match_time: float = 0.0
var match_phase: int = GameConstants.MATCH_LOBBY
var winner_team: int = GameConstants.TEAM_NONE
var next_wave_time: float = GameConstants.CREEP_WAVE_FIRST_SEC
var next_entity_id: int = 100

var ships: Array[ShipState] = []
var creeps: Array[CreepState] = []
var structures: Array[StructureState] = []
var projectiles: Array[ProjectileState] = []

var projectile_events: Array[Dictionary] = []
var damage_events: Array[Dictionary] = []
var ability_events: Array[Dictionary] = []


func alloc_id() -> int:
	var allocated: int = next_entity_id
	next_entity_id += 1
	return allocated


func get_ship_by_id(ship_id: int) -> ShipState:
	for ship in ships:
		if ship.id == ship_id:
			return ship
	return null


func get_creep_by_id(creep_id: int) -> CreepState:
	for creep in creeps:
		if creep.id == creep_id:
			return creep
	return null


func get_structure_by_id(struct_id: int) -> StructureState:
	for st in structures:
		if st.id == struct_id:
			return st
	return null


func build_snapshot() -> WorldSnapshot:
	var snap := WorldSnapshot.new()
	snap.tick = tick
	snap.match_time = match_time
	snap.match_phase = match_phase
	snap.winner_team = winner_team

	for ship in ships:
		snap.ships.append(ship.to_snapshot_dict())
	for creep in creeps:
		if creep.alive:
			snap.creeps.append(creep.to_snapshot_dict())
	for st in structures:
		snap.structures.append(st.to_snapshot_dict())
	for proj in projectiles:
		if proj.alive:
			snap.projectiles.append(proj.to_snapshot_dict())

	return snap


func drain_events() -> Dictionary:
	var out: Dictionary = {
		"projectile_events": projectile_events.duplicate(true),
		"damage_events": damage_events.duplicate(true),
		"ability_events": ability_events.duplicate(true),
	}
	projectile_events.clear()
	damage_events.clear()
	ability_events.clear()
	return out
