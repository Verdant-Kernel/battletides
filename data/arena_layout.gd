@tool
class_name ArenaLayout
extends RefCounted
## Authoritative Sunken Isles (v0.1) map geometry, spawns, structures, and lane topology.
## All coordinates are in SI meters on the point-symmetric 260 m x 160 m arena.

const CORAL_HARBOR_POS: Vector2 = Vector2(24.0, 136.0)
const VIOLET_HARBOR_POS: Vector2 = Vector2(236.0, 24.0)

const CORAL_STRONGHOLD_POS: Vector2 = Vector2(38.75, 121.25)
const VIOLET_STRONGHOLD_POS: Vector2 = Vector2(221.25, 38.75)

const CORAL_TOWER_NORTH_POS: Vector2 = Vector2(60.0, 60.0)
const CORAL_TOWER_SOUTH_POS: Vector2 = Vector2(105.0, 130.0)
const VIOLET_TOWER_NORTH_POS: Vector2 = Vector2(155.0, 30.0)
const VIOLET_TOWER_SOUTH_POS: Vector2 = Vector2(200.0, 100.0)

const CAPSULE_ANGLE_RAD: float = -0.3141592653589793 # -18.0 degrees


static func get_islands() -> Array[Dictionary]:
	## Returns all smooth-collider archipelago islands (circles and rotated capsules).
	return [
		{
			"kind": "circle",
			"pos": Vector2(130.0, 53.75),
			"radius": 7.0,
			"half_len": 0.0,
			"angle": 0.0,
		},
		{
			"kind": "circle",
			"pos": Vector2(130.0, 106.25),
			"radius": 7.0,
			"half_len": 0.0,
			"angle": 0.0,
		},
		{
			"kind": "circle",
			"pos": Vector2(86.25, 98.75),
			"radius": 8.0,
			"half_len": 0.0,
			"angle": 0.0,
		},
		{
			"kind": "circle",
			"pos": Vector2(173.75, 61.25),
			"radius": 8.0,
			"half_len": 0.0,
			"angle": 0.0,
		},
		# Shifted +/-1.5 m along X from original positions to widen the North and South narrows
		# to ~5.88 m clear water: passable for Zephyr Sloop (4.80 m dia) with ~1.08 m margin,
		# while remaining tighter than Ironclad Brig (6.20 m dia).
		{
			"kind": "capsule",
			"pos": Vector2(102.875, 62.5),
			"radius": 8.75,
			"half_len": 6.875,
			"angle": CAPSULE_ANGLE_RAD,
		},
		{
			"kind": "capsule",
			"pos": Vector2(157.125, 97.5),
			"radius": 8.75,
			"half_len": 6.875,
			"angle": CAPSULE_ANGLE_RAD,
		},
	]


static func get_harbors() -> Dictionary:
	## Returns the Harbor repair/shop aura definitions keyed by team ID.
	return {
		GameConstants.TEAM_CORAL: {
			"pos": CORAL_HARBOR_POS,
			"radius": GameConstants.HARBOR_RADIUS,
		},
		GameConstants.TEAM_VIOLET: {
			"pos": VIOLET_HARBOR_POS,
			"radius": GameConstants.HARBOR_RADIUS,
		},
	}


static func get_spawn_pose(team: int, slot_idx: int) -> Dictionary:
	## Returns non-overlapping Harbor spawn position and heading for a 0..2 team slot.
	## Slot 0 sits at Harbor center; slots 1 and 2 fan astern with +/- 4.0 m lateral offset
	## so even three Ironclad Brigs (radius 3.1 m) spawn with >= 6.4 m separation.
	var center: Vector2 = CORAL_HARBOR_POS
	var heading: float = -PI * 0.25 # -45 deg (facing NE)
	if team == GameConstants.TEAM_VIOLET:
		center = VIOLET_HARBOR_POS
		heading = 3.0 * PI * 0.25 # +135 deg (facing SW)

	var forward: Vector2 = Vector2.from_angle(heading)
	var perp: Vector2 = Vector2(-forward.y, forward.x)
	var normalized_slot: int = posmod(slot_idx, 3)
	var offset: Vector2 = Vector2.ZERO
	if normalized_slot == 1:
		offset = -forward * 5.0 - perp * 4.0
	elif normalized_slot == 2:
		offset = -forward * 5.0 + perp * 4.0

	return {
		"pos": center + offset,
		"heading": heading,
	}


static func get_initial_structures() -> Array[Dictionary]:
	## Returns initial Strongholds and Defense Towers with deterministic IDs 1..6.
	return [
		{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"kind": GameConstants.STRUCT_STRONGHOLD,
			"lane": -1,
			"pos": CORAL_STRONGHOLD_POS,
			"radius": GameConstants.STRONGHOLD_RADIUS,
			"max_hp": GameConstants.STRONGHOLD_MAX_HP,
		},
		{
			"id": 2,
			"team": GameConstants.TEAM_CORAL,
			"kind": GameConstants.STRUCT_TOWER,
			"lane": GameConstants.LANE_NORTH,
			"pos": CORAL_TOWER_NORTH_POS,
			"radius": GameConstants.TOWER_RADIUS,
			"max_hp": GameConstants.TOWER_MAX_HP,
		},
		{
			"id": 3,
			"team": GameConstants.TEAM_CORAL,
			"kind": GameConstants.STRUCT_TOWER,
			"lane": GameConstants.LANE_SOUTH,
			"pos": CORAL_TOWER_SOUTH_POS,
			"radius": GameConstants.TOWER_RADIUS,
			"max_hp": GameConstants.TOWER_MAX_HP,
		},
		{
			"id": 4,
			"team": GameConstants.TEAM_VIOLET,
			"kind": GameConstants.STRUCT_STRONGHOLD,
			"lane": -1,
			"pos": VIOLET_STRONGHOLD_POS,
			"radius": GameConstants.STRONGHOLD_RADIUS,
			"max_hp": GameConstants.STRONGHOLD_MAX_HP,
		},
		{
			"id": 5,
			"team": GameConstants.TEAM_VIOLET,
			"kind": GameConstants.STRUCT_TOWER,
			"lane": GameConstants.LANE_NORTH,
			"pos": VIOLET_TOWER_NORTH_POS,
			"radius": GameConstants.TOWER_RADIUS,
			"max_hp": GameConstants.TOWER_MAX_HP,
		},
		{
			"id": 6,
			"team": GameConstants.TEAM_VIOLET,
			"kind": GameConstants.STRUCT_TOWER,
			"lane": GameConstants.LANE_SOUTH,
			"pos": VIOLET_TOWER_SOUTH_POS,
			"radius": GameConstants.TOWER_RADIUS,
			"max_hp": GameConstants.TOWER_MAX_HP,
		},
	]


static func get_lane_waypoints(team: int, lane: int) -> PackedVector2Array:
	## Returns the ordered polyline waypoints from allied Stronghold to enemy Stronghold.
	var base: PackedVector2Array
	if lane == GameConstants.LANE_NORTH:
		base = PackedVector2Array([
			CORAL_STRONGHOLD_POS,
			Vector2(55.0, 60.0),
			Vector2(72.5, 30.0),
			Vector2(85.0, 30.0),
			Vector2(130.0, 30.0),
			Vector2(177.5, 30.0),
			VIOLET_STRONGHOLD_POS,
		])
	else:
		base = PackedVector2Array([
			CORAL_STRONGHOLD_POS,
			Vector2(82.5, 130.0),
			Vector2(130.0, 130.0),
			Vector2(175.0, 130.0),
			Vector2(187.5, 130.0),
			Vector2(205.0, 100.0),
			VIOLET_STRONGHOLD_POS,
		])

	if team == GameConstants.TEAM_VIOLET:
		var reversed_arr := PackedVector2Array()
		reversed_arr.resize(base.size())
		for i in range(base.size()):
			reversed_arr[i] = base[base.size() - 1 - i]
		return reversed_arr

	return base


static func get_creep_spawn_pose(team: int, lane: int, boat_idx: int) -> Dictionary:
	## Spawns lane creeps 6.5 m clear of Stronghold along the first lane segment,
	## staggered laterally by +/- 1.8 m across the 3-boat wave.
	var waypoints: PackedVector2Array = get_lane_waypoints(team, lane)
	var origin: Vector2 = waypoints[0]
	var next_wp: Vector2 = waypoints[1]
	var forward: Vector2 = (next_wp - origin).normalized()
	var perp: Vector2 = Vector2(-forward.y, forward.x)
	var lateral_index: int = posmod(boat_idx, GameConstants.CREEP_PER_LANE) - 1
	var lateral_offset: float = float(lateral_index) * GameConstants.CREEP_LATERAL_STAGGER_M

	return {
		"pos": origin + forward * GameConstants.CREEP_SPAWN_OFFSET_M + perp * lateral_offset,
		"heading": forward.angle(),
	}
