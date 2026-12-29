@tool
class_name TestM1SimSandbox
extends McpTestSuite
## Milestone 1 black-box acceptance & regression suite for the pure sim sandbox:
## architectural boundaries, hull & arena specs, propulsion & drift,
## island/structure/perimeter/ship collision resolution, snapshot separation & main scene load.

const SIM_DIR := "res://sim"
const EPS := 0.01


func suite_name() -> String:
	return "m1_sim_sandbox"


# ------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------

func _collect_gd_files_recursive(dir_path: String) -> PackedStringArray:
	var out := PackedStringArray()
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while entry != "":
		if not entry.begins_with("."):
			var full_path: String = dir_path.path_join(entry)
			if dir.current_is_dir():
				out.append_array(_collect_gd_files_recursive(full_path))
			elif entry.ends_with(".gd"):
				out.append(full_path)
		entry = dir.get_next()
	dir.list_dir_end()
	return out


func _find_ship_snap(snap: WorldState.WorldSnapshot, ship_id: int) -> Dictionary:
	for s in snap.ships:
		if int(s.get("id", -1)) == ship_id:
			return s
	return {}


func _capsule_surface_distance(point: Vector2, isl: Dictionary) -> float:
	var cap_pos: Vector2 = isl.get("pos", Vector2.ZERO)
	var half_len: float = float(isl.get("half_len", 0.0))
	var angle: float = float(isl.get("angle", 0.0))
	var radius: float = float(isl.get("radius", 0.0))
	var axis: Vector2 = Vector2.from_angle(angle)
	var proj: float = clampf((point - cap_pos).dot(axis), -half_len, half_len)
	var closest: Vector2 = cap_pos + axis * proj
	return point.distance_to(closest) - radius


func _step_world_seconds(sim: SimWorld, seconds: float) -> void:
	var ticks: int = roundi(seconds / GameConstants.SIM_DT)
	for _i in range(ticks):
		sim.step(GameConstants.SIM_DT)


# ------------------------------------------------------------------------------
# 1. Hard Architectural Boundary
# ------------------------------------------------------------------------------

func test_sim_architectural_boundary_has_zero_node_or_physics_imports() -> void:
	var gd_files: PackedStringArray = _collect_gd_files_recursive(SIM_DIR)
	assert_gt(gd_files.size(), 0, "Expected at least one .gd file under res://sim/")

	var forbidden_patterns: Array[String] = [
		"\\bNode2D\\b",
		"\\bNode3D\\b",
		"\\bPhysicsServer2D\\b",
		"\\bPhysicsServer3D\\b",
		"\\bCanvasItem\\b",
		"\\bSceneTree\\b",
		"\\bMultiplayerAPI\\b",
		"\\bInput\\b",
		"\\bextends\\s+Node\\b",
	]

	var compiled: Array[Dictionary] = []
	for pat in forbidden_patterns:
		var rx := RegEx.new()
		var err: Error = rx.compile(pat)
		assert_eq(err, OK, "Regex failed to compile: %s" % pat)
		compiled.append({"pattern": pat, "regex": rx})

	var violations: Array[String] = []
	for file_path in gd_files:
		var text: String = FileAccess.get_file_as_string(file_path)
		assert_false(text.is_empty(), "Failed to read sim file: %s" % file_path)
		for entry in compiled:
			var rx: RegEx = entry["regex"]
			var m: RegExMatch = rx.search(text)
			if m != null:
				violations.append("%s matched %s (%s)" % [file_path, entry["pattern"], m.get_string()])

	assert_eq(violations.size(), 0, "Forbidden scene/physics symbols found in res://sim/: %s" % str(violations))


# ------------------------------------------------------------------------------
# 2. Hull & Arena Specs
# ------------------------------------------------------------------------------

func test_hull_specs_match_gdd_and_spec() -> void:
	var sloop: Dictionary = GameConstants.get_hull(GameConstants.HULL_SLOOP)
	assert_eq(String(sloop.get("name", "")), "Zephyr Sloop")
	assert_eq(float(sloop.get("max_hp", 0.0)), 900.0)
	assert_eq(float(sloop.get("radius", 0.0)), 2.4)
	assert_eq(float(sloop.get("top_speed", 0.0)), 13.5)
	assert_eq(float(sloop.get("turn_rate_deg", 0.0)), 165.0)
	assert_eq(float(sloop.get("lateral_damping", 0.0)), 2.2)
	assert_eq(float(sloop.get("forward_drag", 0.0)), 0.65)
	assert_eq(float(sloop.get("passive_turn_rev_mult", 0.0)), 1.20)

	var brig: Dictionary = GameConstants.get_hull(GameConstants.HULL_BRIG)
	assert_eq(String(brig.get("name", "")), "Ironclad Brig")
	assert_eq(float(brig.get("max_hp", 0.0)), 1450.0)
	assert_eq(float(brig.get("radius", 0.0)), 3.1)
	assert_eq(float(brig.get("top_speed", 0.0)), 9.5)
	assert_eq(float(brig.get("turn_rate_deg", 0.0)), 95.0)
	assert_eq(float(brig.get("lateral_damping", 0.0)), 0.8)
	assert_eq(float(brig.get("forward_drag", 0.0)), 0.40)
	assert_eq(float(brig.get("passive_slow_dur_mult", 0.0)), 0.60)
	assert_eq(float(brig.get("passive_knockback_mult", 0.0)), 0.60)


func test_sunken_isles_arena_geometry_and_initial_structures() -> void:
	assert_eq(GameConstants.ARENA_WIDTH, 260.0)
	assert_eq(GameConstants.ARENA_HEIGHT, 160.0)

	var harbors: Dictionary = ArenaLayout.get_harbors()
	assert_true(harbors.has(GameConstants.TEAM_CORAL))
	assert_true(harbors.has(GameConstants.TEAM_VIOLET))
	var coral_h: Dictionary = harbors[GameConstants.TEAM_CORAL]
	var violet_h: Dictionary = harbors[GameConstants.TEAM_VIOLET]
	assert_eq(coral_h["pos"], Vector2(24.0, 136.0))
	assert_eq(float(coral_h["radius"]), 17.0)
	assert_eq(violet_h["pos"], Vector2(236.0, 24.0))
	assert_eq(float(violet_h["radius"]), 17.0)

	var islands: Array[Dictionary] = ArenaLayout.get_islands()
	assert_eq(islands.size(), 6, "Expected 6 islands (4 circular + 2 rotated capsules)")
	var circle_count: int = 0
	var capsule_count: int = 0
	for isl in islands:
		var kind: String = String(isl.get("kind", ""))
		if kind == "circle":
			circle_count += 1
		elif kind == "capsule":
			capsule_count += 1
			assert_true(absf(rad_to_deg(float(isl.get("angle", 0.0))) + 18.0) < 0.01, "Capsule angle should be -18 deg")
			assert_eq(float(isl.get("half_len", 0.0)), 6.875)
			assert_eq(float(isl.get("radius", 0.0)), 8.75)
	assert_eq(circle_count, 4, "Expected 4 circular islands")
	assert_eq(capsule_count, 2, "Expected 2 rotated capsule islands")

	var structures: Array[Dictionary] = ArenaLayout.get_initial_structures()
	assert_eq(structures.size(), 6, "Expected 6 initial structures (2 Strongholds + 4 Defense Towers)")
	var strongholds: int = 0
	var towers: int = 0
	for st in structures:
		var kind: int = int(st.get("kind", 0))
		if kind == GameConstants.STRUCT_STRONGHOLD:
			strongholds += 1
			assert_eq(float(st.get("max_hp", 0.0)), 3500.0)
			assert_eq(float(st.get("radius", 0.0)), 4.5)
		elif kind == GameConstants.STRUCT_TOWER:
			towers += 1
			assert_eq(float(st.get("max_hp", 0.0)), 1800.0)
			assert_eq(float(st.get("radius", 0.0)), 3.0)
	assert_eq(strongholds, 2)
	assert_eq(towers, 4)

	# Verify 3v3 Brig spawn slots do not overlap inside either Harbor.
	var brig_rad: float = float(GameConstants.get_hull(GameConstants.HULL_BRIG)["radius"])
	for team_id in [GameConstants.TEAM_CORAL, GameConstants.TEAM_VIOLET]:
		var poses: Array[Vector2] = []
		for slot_i in range(3):
			poses.append(ArenaLayout.get_spawn_pose(team_id, slot_i)["pos"])
		for i in range(3):
			for j in range(i + 1, 3):
				assert_gt(poses[i].distance_to(poses[j]), brig_rad * 2.0, "Spawn slots must not overlap")


# ------------------------------------------------------------------------------
# 3. Propulsion, Drift & Swifter Turn Passive
# ------------------------------------------------------------------------------

func test_sloop_and_brig_accelerate_to_and_never_exceed_top_speed() -> void:
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(40.0, 20.0),
				"heading": 0.0,
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_BRIG,
				"pos": Vector2(40.0, 140.0),
				"heading": 0.0,
			},
		],
	})

	var cmd := PlayerCommand.new(1, Vector2(1.0, 0.0), Vector2.ZERO, 0)
	var sloop_peak: float = 0.0
	var brig_peak: float = 0.0

	# Sail straight +X for 4 seconds in open water (y=20 and y=140 have clear horizontal lanes from x=40..130).
	for _i in range(120):
		sim.submit_command(1, cmd)
		sim.submit_command(2, cmd)
		sim.step(GameConstants.SIM_DT)
		var s1 := sim.world.get_ship_by_id(1)
		var s2 := sim.world.get_ship_by_id(2)
		sloop_peak = maxf(sloop_peak, s1.vel.length())
		brig_peak = maxf(brig_peak, s2.vel.length())
		assert_true(s1.vel.length() <= 13.5 + 1e-4, "Sloop must never exceed 13.5 m/s")
		assert_true(s2.vel.length() <= 9.5 + 1e-4, "Brig must never exceed 9.5 m/s")

	var sloop_final: float = sim.world.get_ship_by_id(1).vel.length()
	var brig_final: float = sim.world.get_ship_by_id(2).vel.length()
	assert_true(absf(sloop_final - 13.5) < 0.15, "Sloop should reach ~13.5 m/s, got %.3f" % sloop_final)
	assert_true(absf(brig_final - 9.5) < 0.15, "Brig should reach ~9.5 m/s, got %.3f" % brig_final)
	assert_true(sloop_peak <= 13.5 + 1e-4)
	assert_true(brig_peak <= 9.5 + 1e-4)


func test_brig_retains_significantly_more_lateral_drift_than_sloop() -> void:
	var prop := DirectionalInertiaPropulsion.new()

	# Case A: Both ships enter a 90 deg heading change carrying 9.5 m/s along +X
	# while facing +Y (90 deg turn) and throttling +Y for 0.6 s (18 ticks).
	var sloop := ShipState.new()
	sloop.apply_hull_stats(GameConstants.HULL_SLOOP, false)
	sloop.heading = PI * 0.5
	sloop.vel = Vector2(9.5, 0.0)

	var brig := ShipState.new()
	brig.apply_hull_stats(GameConstants.HULL_BRIG, false)
	brig.heading = PI * 0.5
	brig.vel = Vector2(9.5, 0.0)

	var steer_y := PlayerCommand.new(1, Vector2(0.0, 1.0), Vector2.ZERO, 0)
	for _i in range(18): # 18 * (1/30) = 0.6 s
		prop.step(sloop, steer_y, GameConstants.SIM_DT)
		prop.step(brig, steer_y, GameConstants.SIM_DT)

	# Hull-local lateral axis (right vector) when heading = +PI/2 is (-1, 0).
	var sloop_lat: float = absf(sloop.vel.x)
	var brig_lat: float = absf(brig.vel.x)
	assert_gt(brig_lat, sloop_lat * 2.0, "Brig lateral drift after 0.6 s (%.2f m/s) should be >2x Sloop (%.2f m/s)" % [brig_lat, sloop_lat])
	assert_true(absf(sloop_lat - 9.5 * exp(-2.2 * 0.6)) < 0.05, "Sloop lateral decay should follow 2.2 /s")
	assert_true(absf(brig_lat - 9.5 * exp(-0.8 * 0.6)) < 0.05, "Brig lateral decay should follow 0.8 /s")

	# Case B: End-to-end 90-degree turn from cruising in SimWorld; Brig still carries greater lateral slip fraction.
	var sim := SimWorld.new()
	sim.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(40.0, 20.0),
				"heading": 0.0,
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_BRIG,
				"pos": Vector2(40.0, 140.0),
				"heading": 0.0,
			},
		],
	})
	sim.world.get_ship_by_id(1).vel = Vector2(13.5, 0.0)
	sim.world.get_ship_by_id(2).vel = Vector2(9.5, 0.0)

	# Steer 90 deg (+Y for Sloop, -Y for Brig to stay well inside bounds) for 0.9 s.
	var cmd_up := PlayerCommand.new(1, Vector2(0.0, 1.0), Vector2.ZERO, 0)
	var cmd_down := PlayerCommand.new(1, Vector2(0.0, -1.0), Vector2.ZERO, 0)
	for _i in range(27):
		sim.submit_command(1, cmd_up)
		sim.submit_command(2, cmd_down)
		sim.step(GameConstants.SIM_DT)

	var s1 := sim.world.get_ship_by_id(1)
	var s2 := sim.world.get_ship_by_id(2)
	var s1_right := Vector2(-sin(s1.heading), cos(s1.heading))
	var s2_right := Vector2(-sin(s2.heading), cos(s2.heading))
	var s1_lat_ratio: float = absf(s1.vel.dot(s1_right)) / maxf(s1.vel.length(), 0.01)
	var s2_lat_ratio: float = absf(s2.vel.dot(s2_right)) / maxf(s2.vel.length(), 0.01)
	assert_gt(s2_lat_ratio, s1_lat_ratio * 1.5, "Brig drift ratio (%.3f) should significantly exceed Sloop (%.3f)" % [s2_lat_ratio, s1_lat_ratio])


func test_sloop_swifter_turn_passive_grants_20_percent_bonus_over_90_deg() -> void:
	var prop := DirectionalInertiaPropulsion.new()
	var dt: float = GameConstants.SIM_DT

	# Normal turn (<= 90 deg: 60 deg diff) -> base 165 deg/s
	var sloop_norm := ShipState.new()
	sloop_norm.apply_hull_stats(GameConstants.HULL_SLOOP, false)
	sloop_norm.heading = 0.0
	var cmd_60 := PlayerCommand.new(1, Vector2.from_angle(deg_to_rad(60.0)), Vector2.ZERO, 0)
	prop.step(sloop_norm, cmd_60, dt)
	var expected_norm: float = deg_to_rad(165.0) * dt
	assert_true(absf(sloop_norm.heading - expected_norm) < 1e-4, "Sloop <=90 deg turn should use 165 deg/s")

	# Sharp reversal (> 90 deg: 135 deg diff) -> +20% (198 deg/s)
	var sloop_rev := ShipState.new()
	sloop_rev.apply_hull_stats(GameConstants.HULL_SLOOP, false)
	sloop_rev.heading = 0.0
	var cmd_135 := PlayerCommand.new(1, Vector2.from_angle(deg_to_rad(135.0)), Vector2.ZERO, 0)
	prop.step(sloop_rev, cmd_135, dt)
	var expected_rev: float = deg_to_rad(165.0) * 1.20 * dt
	assert_true(absf(sloop_rev.heading - expected_rev) < 1e-4, "Sloop >90 deg turn should gain +20%% (198 deg/s)")
	assert_true(absf((sloop_rev.heading / sloop_norm.heading) - 1.20) < 1e-3)

	# Brig has no reversal turn bonus (1.00x)
	var brig_rev := ShipState.new()
	brig_rev.apply_hull_stats(GameConstants.HULL_BRIG, false)
	brig_rev.heading = 0.0
	prop.step(brig_rev, cmd_135, dt)
	var expected_brig: float = deg_to_rad(95.0) * dt
	assert_true(absf(brig_rev.heading - expected_brig) < 1e-4, "Brig should turn at base 95 deg/s even on >90 deg reversal")


# ------------------------------------------------------------------------------
# 4. Island Sliding, Structure Sliding, Perimeter Bounds & Ship-Ship Separation
# ------------------------------------------------------------------------------

func test_circular_island_head_on_and_angled_sliding_zero_penetration_and_zero_damage() -> void:
	# Circular island at (130.0, 53.75), r = 7.0
	var isl_pos := Vector2(130.0, 53.75)
	var isl_r := 7.0

	# Head-on collision
	var sim_head := SimWorld.new()
	sim_head.setup_match({
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"pos": isl_pos + Vector2(-14.0, 0.0),
			"heading": 0.0,
		}],
	})
	var cmd_east := PlayerCommand.new(1, Vector2(1.0, 0.0), Vector2.ZERO, 0)
	for _i in range(60):
		sim_head.submit_command(1, cmd_east)
		sim_head.step(GameConstants.SIM_DT)
		var ship := sim_head.world.get_ship_by_id(1)
		assert_true(ship.pos.distance_to(isl_pos) >= isl_r + ship.radius - EPS, "Head-on circular island penetration")
		assert_eq(ship.hp, ship.max_hp, "Island contact must deal zero damage")

	# Angled glancing collision: approach upper arc straight east -> slides cleanly upward and past
	var sim_angle := SimWorld.new()
	sim_angle.setup_match({
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"pos": isl_pos + Vector2(-11.0, -6.5),
			"heading": 0.0,
		}],
	})
	var start_y: float = sim_angle.world.get_ship_by_id(1).pos.y
	var cmd_angled := PlayerCommand.new(1, Vector2(1.0, 0.0), Vector2.ZERO, 0)
	for _i in range(90):
		sim_angle.submit_command(1, cmd_angled)
		sim_angle.step(GameConstants.SIM_DT)
		var ship := sim_angle.world.get_ship_by_id(1)
		assert_true(ship.pos.distance_to(isl_pos) >= isl_r + ship.radius - EPS, "Angled circular island penetration")
		assert_eq(ship.hp, ship.max_hp)

	var end_ship := sim_angle.world.get_ship_by_id(1)
	assert_gt(end_ship.pos.x, isl_pos.x, "Ship should slide past circular island without snagging")
	assert_true(end_ship.pos.y < start_y, "Ship should slide upward along tangent")


func test_rotated_capsule_island_head_on_and_angled_sliding() -> void:
	# NW rotated capsule at (102.875, 62.5), half_len = 6.875, radius = 8.75, angle = -18 deg
	var islands: Array[Dictionary] = ArenaLayout.get_islands()
	var cap: Dictionary = {}
	for isl in islands:
		if String(isl.get("kind", "")) == "capsule":
			cap = isl
			break
	assert_false(cap.is_empty(), "Expected rotated capsule island")
	var cap_pos: Vector2 = cap["pos"]
	var cap_angle: float = float(cap["angle"])
	var normal_perp: Vector2 = Vector2.from_angle(cap_angle + PI * 0.5)

	# Head-on into the capsule broadside
	var sim_head := SimWorld.new()
	sim_head.setup_match({
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_BRIG,
			"pos": cap_pos - normal_perp * 16.0,
			"heading": normal_perp.angle(),
		}],
	})
	var cmd_into := PlayerCommand.new(1, normal_perp, Vector2.ZERO, 0)
	for _i in range(60):
		sim_head.submit_command(1, cmd_into)
		sim_head.step(GameConstants.SIM_DT)
		var ship := sim_head.world.get_ship_by_id(1)
		var surf_dist: float = _capsule_surface_distance(ship.pos, cap)
		assert_true(surf_dist >= ship.radius - EPS, "Head-on capsule penetration: surf_dist=%.4f" % surf_dist)
		assert_eq(ship.hp, ship.max_hp)

	# Angled slide along the rotated capsule spine
	var along: Vector2 = Vector2.from_angle(cap_angle)
	var angled_dir: Vector2 = (along * 0.75 + normal_perp * 0.65).normalized()
	var sim_slide := SimWorld.new()
	sim_slide.setup_match({
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"pos": cap_pos - normal_perp * 15.0 - along * 6.0,
			"heading": angled_dir.angle(),
		}],
	})
	var start_proj: float = (sim_slide.world.get_ship_by_id(1).pos - cap_pos).dot(along)
	var cmd_slide := PlayerCommand.new(1, angled_dir, Vector2.ZERO, 0)
	for _i in range(90):
		sim_slide.submit_command(1, cmd_slide)
		sim_slide.step(GameConstants.SIM_DT)
		var ship := sim_slide.world.get_ship_by_id(1)
		var surf_dist: float = _capsule_surface_distance(ship.pos, cap)
		assert_true(surf_dist >= ship.radius - EPS, "Angled capsule penetration: surf_dist=%.4f" % surf_dist)
		assert_eq(ship.hp, ship.max_hp)

	var end_proj: float = (sim_slide.world.get_ship_by_id(1).pos - cap_pos).dot(along)
	assert_gt(end_proj - start_proj, 10.0, "Ship should slide smoothly along rotated capsule edge")


func test_structure_sliding_perimeter_bounds_and_ship_ship_separation() -> void:
	# 1) Structure sliding: glancing approach against Coral North Tower at (60.0, 60.0), r = 3.0
	var tower_pos := ArenaLayout.CORAL_TOWER_NORTH_POS
	var tower_r := GameConstants.TOWER_RADIUS
	var sim_struct := SimWorld.new()
	sim_struct.setup_match({
		"players": [{
			"id": 1,
			"team": GameConstants.TEAM_CORAL,
			"hull_id": GameConstants.HULL_SLOOP,
			"pos": tower_pos + Vector2(-8.0, 3.5),
			"heading": 0.0,
		}],
	})
	var cmd_tower := PlayerCommand.new(1, Vector2(1.0, 0.0), Vector2.ZERO, 0)
	for _i in range(75):
		sim_struct.submit_command(1, cmd_tower)
		sim_struct.step(GameConstants.SIM_DT)
		var ship := sim_struct.world.get_ship_by_id(1)
		assert_true(ship.pos.distance_to(tower_pos) >= tower_r + ship.radius - EPS, "Structure penetration")
		assert_eq(ship.hp, ship.max_hp)
	assert_gt(sim_struct.world.get_ship_by_id(1).pos.x, tower_pos.x, "Ship should slide cleanly past tower")

	# 2) Arena perimeter clamping (x = 0 and y = 0 corner + max bounds)
	var sim_bounds := SimWorld.new()
	sim_bounds.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(6.0, 6.0),
				"heading": -3.0 * PI * 0.25,
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_BRIG,
				"pos": Vector2(254.0, 154.0),
				"heading": PI * 0.25,
			},
		],
	})
	var cmd_nw := PlayerCommand.new(1, Vector2(-1.0, -1.0).normalized(), Vector2.ZERO, 0)
	var cmd_se := PlayerCommand.new(1, Vector2(1.0, 1.0).normalized(), Vector2.ZERO, 0)
	for _i in range(60):
		sim_bounds.submit_command(1, cmd_nw)
		sim_bounds.submit_command(2, cmd_se)
		sim_bounds.step(GameConstants.SIM_DT)
		var s1 := sim_bounds.world.get_ship_by_id(1)
		var s2 := sim_bounds.world.get_ship_by_id(2)
		assert_true(s1.pos.x >= s1.radius - 1e-4 and s1.pos.y >= s1.radius - 1e-4, "Min perimeter clamp failed")
		assert_true(s2.pos.x <= GameConstants.ARENA_WIDTH - s2.radius + 1e-4, "Max X clamp failed")
		assert_true(s2.pos.y <= GameConstants.ARENA_HEIGHT - s2.radius + 1e-4, "Max Y clamp failed")
		assert_eq(s1.hp, s1.max_hp)
		assert_eq(s2.hp, s2.max_hp)

	var clamped_s1 := sim_bounds.world.get_ship_by_id(1)
	assert_true(absf(clamped_s1.pos.x - clamped_s1.radius) < EPS)
	assert_true(absf(clamped_s1.pos.y - clamped_s1.radius) < EPS)

	# 3) Ship-ship soft separation & zero collision damage
	var sim_pair := SimWorld.new()
	sim_pair.setup_match({
		"players": [
			{
				"id": 1,
				"team": GameConstants.TEAM_CORAL,
				"hull_id": GameConstants.HULL_SLOOP,
				"pos": Vector2(40.0, 30.0),
				"heading": 0.0,
			},
			{
				"id": 2,
				"team": GameConstants.TEAM_VIOLET,
				"hull_id": GameConstants.HULL_BRIG,
				"pos": Vector2(42.0, 30.0), # intentionally overlapping (dist 2.0 < 2.4 + 3.1 = 5.5)
				"heading": PI,
			},
		],
	})
	var cmd_right := PlayerCommand.new(1, Vector2(1.0, 0.0), Vector2.ZERO, 0)
	var cmd_left := PlayerCommand.new(1, Vector2(-1.0, 0.0), Vector2.ZERO, 0)
	for _i in range(45):
		sim_pair.submit_command(1, cmd_right)
		sim_pair.submit_command(2, cmd_left)
		sim_pair.step(GameConstants.SIM_DT)
		var a := sim_pair.world.get_ship_by_id(1)
		var b := sim_pair.world.get_ship_by_id(2)
		assert_true(a.pos.distance_to(b.pos) >= a.radius + b.radius - EPS, "Ships must remain separated")
		assert_eq(a.hp, a.max_hp, "Ship-ship contact must deal zero collision damage")
		assert_eq(b.hp, b.max_hp, "Ship-ship contact must deal zero collision damage")


# ------------------------------------------------------------------------------
# 5. View Snapshot Separation & Main Scene Load
# ------------------------------------------------------------------------------

func test_snapshot_separation_and_main_scene_load() -> void:
	var sim := SimWorld.new()
	sim.setup_match()
	_step_world_seconds(sim, 0.5)

	var snap: WorldState.WorldSnapshot = sim.build_snapshot()
	assert_true(snap is WorldState.WorldSnapshot, "build_snapshot() must return WorldState.WorldSnapshot")
	assert_gt(snap.tick, 0)
	assert_eq(snap.ships.size(), 2)
	assert_eq(snap.structures.size(), 6)

	for s_dict in snap.ships:
		assert_true(s_dict is Dictionary)
		assert_has_key(s_dict, "id")
		assert_has_key(s_dict, "pos")
		assert_has_key(s_dict, "vel")
		assert_has_key(s_dict, "heading")
		assert_has_key(s_dict, "hp")
		assert_has_key(s_dict, "max_hp")
		assert_has_key(s_dict, "hull_id")
		assert_has_key(s_dict, "docked")
		for val in s_dict.values():
			assert_false(val is Node, "Snapshot must contain pure data, never Node instances")

	var main_res: Resource = ResourceLoader.load("res://scenes/main.tscn")
	assert_true(main_res is PackedScene, "res://scenes/main.tscn must load as a PackedScene")
	var main_scene: PackedScene = main_res as PackedScene
	var inst: Node = main_scene.instantiate()
	track(inst)
	assert_true(inst != null, "res://scenes/main.tscn must instantiate cleanly")
	assert_true(inst is GameController, "Main scene root should be GameController")
