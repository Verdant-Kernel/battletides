@tool
class_name GameConstants
extends RefCounted
## Authoritative v0.1 gameplay, arena, economy, and networking constants for BATTLETIDES.
## Pure data definitions with zero scene-tree or rendering dependencies.

# ------------------------------------------------------------------------------
# Factions & Palette
# ------------------------------------------------------------------------------
const TEAM_NONE: int = 0
const TEAM_CORAL: int = 1
const TEAM_VIOLET: int = 2

const TEAM_NAMES: Dictionary = {
	TEAM_NONE: "Neutral",
	TEAM_CORAL: "Coral Vanguard",
	TEAM_VIOLET: "Violet Fleet",
}

const TEAM_COLORS: Dictionary = {
	TEAM_NONE: {
		"primary": Color("#8B949E"),
		"secondary": Color("#6E7681"),
		"accent": Color("#E6EDF3"),
	},
	TEAM_CORAL: {
		"primary": Color("#FF6B35"),
		"secondary": Color("#FF521B"),
		"accent": Color("#FFC107"),
	},
	TEAM_VIOLET: {
		"primary": Color("#7B2CBF"),
		"secondary": Color("#9D4EDD"),
		"accent": Color("#E0AAFF"),
	},
}

const UI_COLORS: Dictionary = {
	"parchment": Color("#F5EBE0"),
	"aged_scroll": Color("#E6D5B8"),
	"carved_oak": Color("#3B2415"),
	"brass_trim": Color("#B8860B"),
	"sunlit_sea": Color("#1B9AAA"),
}

# ------------------------------------------------------------------------------
# World Dimensions & Fixed Simulation Timing
# ------------------------------------------------------------------------------
const ARENA_WIDTH: float = 260.0
const ARENA_HEIGHT: float = 160.0
const PIXELS_PER_METER: float = 16.0

const SIM_HZ: int = 30
const SIM_DT: float = 1.0 / 30.0
const SNAPSHOT_HZ: int = 20
const SNAPSHOT_DT: float = 1.0 / 20.0
const INTERP_DELAY_SEC: float = 0.100

# ------------------------------------------------------------------------------
# Hull Archetypes
# ------------------------------------------------------------------------------
const HULL_SLOOP: int = 0
const HULL_BRIG: int = 1

const HULLS: Dictionary = {
	HULL_SLOOP: {
		"id": HULL_SLOOP,
		"name": "Zephyr Sloop",
		"role": "Nimble Skirmisher",
		"max_hp": 900.0,
		"radius": 2.4,
		"top_speed": 13.5,
		"accel": 9.0,
		"turn_rate_deg": 165.0,
		"lateral_damping": 2.2,
		"forward_drag": 0.65,
		"hull_active_id": 1, # ABILITY_GALE_SURGE
		"hull_active_cd": 9.0,
		"passive_turn_rev_mult": 1.20,
		"passive_slow_dur_mult": 1.00,
		"passive_knockback_mult": 1.00,
		"passive_name": "Swifter Turn",
		"passive_desc": "+20% turn authority on sharp reversals (> 90 deg).",
	},
	HULL_BRIG: {
		"id": HULL_BRIG,
		"name": "Ironclad Brig",
		"role": "Heavy Brawler",
		"max_hp": 1450.0,
		"radius": 3.1,
		"top_speed": 9.5,
		"accel": 5.5,
		"turn_rate_deg": 95.0,
		"lateral_damping": 0.8,
		"forward_drag": 0.40,
		"hull_active_id": 2, # ABILITY_TIDAL_ANCHOR
		"hull_active_cd": 12.0,
		"passive_turn_rev_mult": 1.00,
		"passive_slow_dur_mult": 0.60,
		"passive_knockback_mult": 0.60,
		"passive_name": "Heavy Bulwark",
		"passive_desc": "40% reduced slow duration and displacement resistance.",
	},
}

# ------------------------------------------------------------------------------
# Weapons (4 Stackable Slots, 75% Sell-Back)
# ------------------------------------------------------------------------------
const WEAPON_NONE: int = 0
const WEAPON_CANNON: int = 1
const WEAPON_MORTAR: int = 2
const WEAPON_HARPOON: int = 3
const WEAPON_COIL: int = 4

const MAX_WEAPON_SLOTS: int = 4
const SELL_REFUND_RATE: float = 0.75

const WEAPONS: Dictionary = {
	WEAPON_NONE: {
		"id": WEAPON_NONE,
		"name": "Empty",
		"cost": 0,
		"refund": 0,
		"range": 0.0,
		"rof": 0.0,
		"cooldown": 0.0,
		"damage": 0.0,
		"proj_speed": 0.0,
		"aoe_radius": 0.0,
		"flight_time": 0.0,
		"chain_range": 0.0,
		"chain_damage": 0.0,
		"slow_pct": 0.0,
		"slow_duration": 0.0,
		"blocked_by_islands": true,
	},
	WEAPON_CANNON: {
		"id": WEAPON_CANNON,
		"name": "Cannon",
		"cost": 250,
		"refund": 188,
		"range": 22.0,
		"rof": 1.00,
		"cooldown": 1.00,
		"damage": 55.0,
		"proj_speed": 34.0,
		"aoe_radius": 0.0,
		"flight_time": 0.0,
		"chain_range": 0.0,
		"chain_damage": 0.0,
		"slow_pct": 0.0,
		"slow_duration": 0.0,
		"blocked_by_islands": true,
	},
	WEAPON_MORTAR: {
		"id": WEAPON_MORTAR,
		"name": "Mortar",
		"cost": 450,
		"refund": 338,
		"range": 38.0,
		"rof": 0.35,
		"cooldown": 1.0 / 0.35,
		"damage": 135.0,
		"proj_speed": 0.0,
		"aoe_radius": 4.5,
		"flight_time": 1.40,
		"chain_range": 0.0,
		"chain_damage": 0.0,
		"slow_pct": 0.0,
		"slow_duration": 0.0,
		"blocked_by_islands": false,
	},
	WEAPON_HARPOON: {
		"id": WEAPON_HARPOON,
		"name": "Frost Harpoon",
		"cost": 350,
		"refund": 263,
		"range": 26.0,
		"rof": 0.65,
		"cooldown": 1.0 / 0.65,
		"damage": 65.0,
		"proj_speed": 42.0,
		"aoe_radius": 0.0,
		"flight_time": 0.0,
		"chain_range": 0.0,
		"chain_damage": 0.0,
		"slow_pct": 0.25,
		"slow_duration": 1.5,
		"blocked_by_islands": true,
	},
	WEAPON_COIL: {
		"id": WEAPON_COIL,
		"name": "Lightning Coil",
		"cost": 550,
		"refund": 413,
		"range": 20.0,
		"rof": 0.55,
		"cooldown": 1.0 / 0.55,
		"damage": 75.0,
		"proj_speed": 0.0,
		"aoe_radius": 0.0,
		"flight_time": 0.0,
		"chain_range": 9.0,
		"chain_damage": 45.0,
		"slow_pct": 0.0,
		"slow_duration": 0.0,
		"blocked_by_islands": true,
	},
}

# ------------------------------------------------------------------------------
# Abilities & Command Deadzones
# ------------------------------------------------------------------------------
const ABILITY_NONE: int = 0
const ABILITY_GALE_SURGE: int = 1
const ABILITY_TIDAL_ANCHOR: int = 2
const ABILITY_RECALL: int = 3

const ABILITY_MASK_HULL: int = 1
const ABILITY_MASK_RECALL: int = 2

const STEER_DEADZONE: float = 0.15
const AIM_DEADZONE: float = 0.20

const GALE_SURGE_CD: float = 9.0
const GALE_SURGE_DURATION: float = 0.25
const GALE_SURGE_SPEED: float = 56.0
const GALE_SURGE_DISTANCE: float = 14.0

const TIDAL_ANCHOR_CD: float = 12.0
const TIDAL_ANCHOR_CAST_RANGE: float = 10.0
const TIDAL_ANCHOR_AOE_RADIUS: float = 9.0
const TIDAL_ANCHOR_DAMAGE: float = 110.0
const TIDAL_ANCHOR_SLOW_PCT: float = 0.35
const TIDAL_ANCHOR_SLOW_DUR: float = 2.5

const RECALL_CD: float = 20.0
const RECALL_INTERRUPT_CD: float = 3.0
const RECALL_CHANNEL_TIME: float = 4.0

const HARBOR_RADIUS: float = 17.0
const HARBOR_HEAL_RATE: float = 0.15

# ------------------------------------------------------------------------------
# Projectiles, Structures, Lanes, Match Phases & Shop Actions
# ------------------------------------------------------------------------------
const PROJ_CREEP: int = 10
const PROJ_TOWER: int = 11
const PROJ_STRONGHOLD: int = 12

const STRUCT_TOWER: int = 1
const STRUCT_STRONGHOLD: int = 2

const LANE_NORTH: int = 0
const LANE_SOUTH: int = 1

const MATCH_LOBBY: int = 0
const MATCH_PLAYING: int = 1
const MATCH_ENDED: int = 2

const SHOP_BUY: int = 1
const SHOP_SELL: int = 2
const SHOP_SWAP_HULL: int = 3

const ATTACKER_HERO: int = 1
const ATTACKER_CREEP: int = 2
const ATTACKER_TOWER: int = 3
const ATTACKER_STRONGHOLD: int = 4

const TARGET_KIND_NONE: int = 0
const TARGET_KIND_SHIP: int = 1
const TARGET_KIND_CREEP: int = 2
const TARGET_KIND_STRUCTURE: int = 3

const STATUS_SLOWED: int = 1
const STATUS_KILL: int = 2
const STATUS_CHAIN: int = 4
const STATUS_AOE: int = 8

const ABILITY_EVENT_GALE_SURGE: int = 1
const ABILITY_EVENT_TIDAL_ANCHOR: int = 2
const ABILITY_EVENT_RECALL_START: int = 3
const ABILITY_EVENT_RECALL_COMPLETE: int = 4
const ABILITY_EVENT_RECALL_CANCEL: int = 5

# ------------------------------------------------------------------------------
# NPC Creeps & Structures
# ------------------------------------------------------------------------------
const CREEP_WAVE_FIRST_SEC: float = 3.0
const CREEP_WAVE_INTERVAL_SEC: float = 25.0
const CREEP_PER_LANE: int = 3
const CREEP_SPAWN_OFFSET_M: float = 6.5
const CREEP_LATERAL_STAGGER_M: float = 1.8

const CREEP_MAX_HP: float = 220.0
const CREEP_SPEED: float = 7.5
const CREEP_RADIUS: float = 1.6
const CREEP_RANGE: float = 14.0
const CREEP_DAMAGE: float = 18.0
const CREEP_ROF: float = 0.80
const CREEP_CD: float = 1.0 / 0.80
const CREEP_PROJ_SPEED: float = 28.0
const CREEP_AGGRO_RADIUS: float = 16.0
const CREEP_LEASH_RADIUS: float = 12.0

const TOWER_MAX_HP: float = 1800.0
const TOWER_RADIUS: float = 3.0
const TOWER_RANGE: float = 24.0
const TOWER_DAMAGE: float = 95.0
const TOWER_ROF: float = 0.85
const TOWER_CD: float = 1.0 / 0.85
const TOWER_PROJ_SPEED: float = 36.0

const STRONGHOLD_MAX_HP: float = 3500.0
const STRONGHOLD_RADIUS: float = 4.5
const STRONGHOLD_RANGE: float = 20.0
const STRONGHOLD_DAMAGE: float = 80.0
const STRONGHOLD_ROF: float = 0.70
const STRONGHOLD_CD: float = 1.0 / 0.70
const STRONGHOLD_PROJ_SPEED: float = 34.0

# ------------------------------------------------------------------------------
# Economy & Respawn Scaling
# ------------------------------------------------------------------------------
const START_GOLD: int = 300
const GOLD_TRICKLE_PER_SEC: float = 3.0
const CREEP_PROX_RADIUS: float = 25.0
const CREEP_PROX_GOLD: int = 25
const CREEP_LAST_HIT_BONUS: int = 6
const HERO_KILL_GOLD: int = 150
const HERO_ASSIST_POOL: int = 75
const ASSIST_WINDOW_SEC: float = 10.0
const DEATH_GOLD_LOSS_RATE: float = 0.15
const DEATH_GOLD_LOSS_CAP: int = 100
const RESPAWN_MIN_SEC: float = 8.0
const RESPAWN_MAX_SEC: float = 18.0
const RESPAWN_SCALE_MATCH_SEC: float = 720.0

# ------------------------------------------------------------------------------
# Networking
# ------------------------------------------------------------------------------
const DEFAULT_PORT: int = 7777
const MAX_PLAYERS: int = 6


static func get_hull(hull_id: int) -> Dictionary:
	if HULLS.has(hull_id):
		return HULLS[hull_id]
	return HULLS[HULL_SLOOP]


static func get_weapon(weapon_id: int) -> Dictionary:
	if WEAPONS.has(weapon_id):
		return WEAPONS[weapon_id]
	return WEAPONS[WEAPON_NONE]


static func get_weapon_sell_value(weapon_id: int) -> int:
	var w: Dictionary = get_weapon(weapon_id)
	var cost: int = int(w.get("cost", 0))
	return roundi(float(cost) * SELL_REFUND_RATE)


static func get_respawn_duration(match_time_s: float) -> float:
	return clampf(
		RESPAWN_MIN_SEC + (match_time_s / RESPAWN_SCALE_MATCH_SEC) * (RESPAWN_MAX_SEC - RESPAWN_MIN_SEC),
		RESPAWN_MIN_SEC,
		RESPAWN_MAX_SEC
	)


static func get_team_color(team_id: int, shade: String = "primary") -> Color:
	var palette: Dictionary = TEAM_COLORS.get(team_id, TEAM_COLORS[TEAM_NONE])
	return palette.get(shade, Color.WHITE)


static func get_opposite_team(team_id: int) -> int:
	if team_id == TEAM_CORAL:
		return TEAM_VIOLET
	if team_id == TEAM_VIOLET:
		return TEAM_CORAL
	return TEAM_NONE
