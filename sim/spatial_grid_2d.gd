@tool
class_name SpatialGrid2D
extends RefCounted
## Pure 2D spatial hash grid and exact circle/capsule collision & raycast math.
## Provides smooth tangential sliding on islands, structures, and arena bounds.

const CELL_SIZE: float = 20.0
const SOLVER_PASSES: int = 3

var _islands: Array[Dictionary] = []
var _structures: Array[Dictionary] = []
var _island_cells: Dictionary = {} # Vector2i -> Array[int]
var _structure_cells: Dictionary = {} # Vector2i -> Array[int]


func _init(islands: Array[Dictionary], structures: Array = []) -> void:
	_islands = []
	for isl in islands:
		_islands.append(isl.duplicate(true))
	_rebuild_island_grid()
	update_structures(structures)


func update_structures(structures: Array) -> void:
	## Refreshes active structure colliders (accepts Dictionaries or StructureState objects).
	_structures.clear()
	for entry in structures:
		if entry is Dictionary:
			var alive: bool = bool(entry.get("alive", true))
			var hp: float = float(entry.get("hp", 1.0))
			if alive and hp > 0.0:
				_structures.append({
					"id": int(entry.get("id", 0)),
					"pos": entry.get("pos", Vector2.ZERO),
					"radius": float(entry.get("radius", 3.0)),
					"alive": true,
				})
		elif entry != null:
			var st_alive: bool = bool(entry.get("alive"))
			var st_hp: float = float(entry.get("hp"))
			if st_alive and st_hp > 0.0:
				_structures.append({
					"id": int(entry.get("id")),
					"pos": entry.get("pos"),
					"radius": float(entry.get("radius")),
					"alive": true,
				})
	_rebuild_structure_grid()


func resolve_ship_environment(
	pos: Vector2,
	vel: Vector2,
	radius: float,
	collide_structures: bool = true
) -> Dictionary:
	## Resolves circle collisions against islands, optional structures, and arena bounds.
	## Projects inward velocity onto collision tangents so ships slide cleanly without bounce or snagging.
	var p: Vector2 = pos
	var v: Vector2 = vel

	for _pass_idx in range(SOLVER_PASSES):
		var island_indices: Array[int] = _query_island_indices(p, radius + 1.0)
		for idx in island_indices:
			var isl: Dictionary = _islands[idx]
			var resolved: Dictionary = _resolve_circle_vs_island(p, v, radius, isl)
			p = resolved["pos"]
			v = resolved["vel"]

		if collide_structures:
			var struct_indices: Array[int] = _query_structure_indices(p, radius + 1.0)
			for idx in struct_indices:
				var st: Dictionary = _structures[idx]
				var st_pos: Vector2 = st["pos"]
				var st_rad: float = float(st["radius"])
				var resolved: Dictionary = _resolve_circle_vs_circle(p, v, radius, st_pos, st_rad)
				p = resolved["pos"]
				v = resolved["vel"]

		var min_x: float = radius
		var max_x: float = GameConstants.ARENA_WIDTH - radius
		var min_y: float = radius
		var max_y: float = GameConstants.ARENA_HEIGHT - radius

		if p.x < min_x:
			p.x = min_x
			if v.x < 0.0:
				v.x = 0.0
		elif p.x > max_x:
			p.x = max_x
			if v.x > 0.0:
				v.x = 0.0

		if p.y < min_y:
			p.y = min_y
			if v.y < 0.0:
				v.y = 0.0
		elif p.y > max_y:
			p.y = max_y
			if v.y > 0.0:
				v.y = 0.0

	return {
		"pos": p,
		"vel": v,
	}


func resolve_ship_pair(
	a_pos: Vector2,
	a_rad: float,
	b_pos: Vector2,
	b_rad: float
) -> Dictionary:
	## Soft symmetric circle separation between two ships without stun-lock or ramming damage.
	var diff: Vector2 = b_pos - a_pos
	var min_dist: float = a_rad + b_rad
	var dist_sq: float = diff.length_squared()
	if dist_sq >= min_dist * min_dist:
		return {
			"a_pos": a_pos,
			"b_pos": b_pos,
		}

	var dist: float = sqrt(dist_sq)
	var normal: Vector2 = Vector2.RIGHT
	if dist > 1e-5:
		normal = diff / dist
	var push: float = 0.5 * (min_dist - dist)
	return {
		"a_pos": a_pos - normal * push,
		"b_pos": b_pos + normal * push,
	}


func segment_blocked_by_island(from_pos: Vector2, to_pos: Vector2) -> bool:
	return segment_hits_island_t(from_pos, to_pos) <= 1.0


func segment_hits_island_t(from_pos: Vector2, to_pos: Vector2) -> float:
	## Returns smallest hit parameter t in [0.0, 1.0] against any island, or 2.0 if unblocked.
	var best_t: float = 2.0
	var min_pt := Vector2(minf(from_pos.x, to_pos.x), minf(from_pos.y, to_pos.y))
	var max_pt := Vector2(maxf(from_pos.x, to_pos.x), maxf(from_pos.y, to_pos.y))
	var candidates: Array[int] = _query_island_indices_aabb(min_pt, max_pt)
	for idx in candidates:
		var isl: Dictionary = _islands[idx]
		var t: float = _segment_hits_island_single_t(from_pos, to_pos, isl)
		if t < best_t:
			best_t = t
	return best_t


func segment_hits_circle_t(
	from_pos: Vector2,
	to_pos: Vector2,
	center: Vector2,
	radius: float
) -> float:
	## Exact swept segment vs circle intersection returning t in [0.0, 1.0], or 2.0 on miss.
	var f: Vector2 = from_pos - center
	var r_sq: float = radius * radius
	if f.length_squared() <= r_sq:
		return 0.0

	var d: Vector2 = to_pos - from_pos
	var a: float = d.length_squared()
	if a <= 1e-10:
		return 2.0

	var b: float = 2.0 * f.dot(d)
	var c: float = f.length_squared() - r_sq
	var disc: float = b * b - 4.0 * a * c
	if disc < 0.0:
		return 2.0

	var sqrt_disc: float = sqrt(disc)
	var inv_2a: float = 0.5 / a
	var t1: float = (-b - sqrt_disc) * inv_2a
	if t1 >= 0.0 and t1 <= 1.0:
		return t1

	var t2: float = (-b + sqrt_disc) * inv_2a
	if t2 >= 0.0 and t2 <= 1.0:
		return t2

	return 2.0


func _resolve_circle_vs_island(
	pos: Vector2,
	vel: Vector2,
	radius: float,
	isl: Dictionary
) -> Dictionary:
	var kind: String = String(isl.get("kind", "circle"))
	var isl_pos: Vector2 = isl.get("pos", Vector2.ZERO)
	var isl_rad: float = float(isl.get("radius", 1.0))

	if kind == "capsule":
		var half_len: float = float(isl.get("half_len", 0.0))
		var angle: float = float(isl.get("angle", 0.0))
		var axis: Vector2 = Vector2.from_angle(angle)
		var proj: float = clampf((pos - isl_pos).dot(axis), -half_len, half_len)
		var closest: Vector2 = isl_pos + axis * proj
		return _resolve_circle_vs_circle(pos, vel, radius, closest, isl_rad)

	return _resolve_circle_vs_circle(pos, vel, radius, isl_pos, isl_rad)


func _resolve_circle_vs_circle(
	pos: Vector2,
	vel: Vector2,
	radius: float,
	obs_pos: Vector2,
	obs_rad: float
) -> Dictionary:
	var diff: Vector2 = pos - obs_pos
	var min_dist: float = radius + obs_rad
	var dist_sq: float = diff.length_squared()
	if dist_sq >= min_dist * min_dist:
		return {
			"pos": pos,
			"vel": vel,
		}

	var dist: float = sqrt(dist_sq)
	var normal: Vector2 = Vector2.RIGHT
	if dist > 1e-5:
		normal = diff / dist
	var out_pos: Vector2 = obs_pos + normal * min_dist
	var out_vel: Vector2 = vel
	var vn: float = out_vel.dot(normal)
	if vn < 0.0:
		out_vel -= normal * vn
	return {
		"pos": out_pos,
		"vel": out_vel,
	}


func _segment_hits_island_single_t(
	from_pos: Vector2,
	to_pos: Vector2,
	isl: Dictionary
) -> float:
	var kind: String = String(isl.get("kind", "circle"))
	var isl_pos: Vector2 = isl.get("pos", Vector2.ZERO)
	var isl_rad: float = float(isl.get("radius", 1.0))

	if kind == "capsule":
		var half_len: float = float(isl.get("half_len", 0.0))
		var angle: float = float(isl.get("angle", 0.0))
		return _segment_hits_capsule_t(from_pos, to_pos, isl_pos, half_len, isl_rad, angle)

	return segment_hits_circle_t(from_pos, to_pos, isl_pos, isl_rad)


func _segment_hits_capsule_t(
	from_pos: Vector2,
	to_pos: Vector2,
	cap_pos: Vector2,
	half_len: float,
	radius: float,
	angle: float
) -> float:
	# Transform endpoints into capsule-local coordinates where spine lies on x in [-half_len, half_len].
	var a: Vector2 = (from_pos - cap_pos).rotated(-angle)
	var b: Vector2 = (to_pos - cap_pos).rotated(-angle)

	var clamped_x: float = clampf(a.x, -half_len, half_len)
	if (a - Vector2(clamped_x, 0.0)).length_squared() <= radius * radius:
		return 0.0

	var best_t: float = 2.0
	var t_left: float = segment_hits_circle_t(a, b, Vector2(-half_len, 0.0), radius)
	if t_left < best_t:
		best_t = t_left

	var t_right: float = segment_hits_circle_t(a, b, Vector2(half_len, 0.0), radius)
	if t_right < best_t:
		best_t = t_right

	var dy: float = b.y - a.y
	if absf(dy) > 1e-8:
		var dx: float = b.x - a.x
		for y_edge in [-radius, radius]:
			var t_edge: float = (y_edge - a.y) / dy
			if t_edge >= 0.0 and t_edge <= 1.0 and t_edge < best_t:
				var hit_x: float = a.x + dx * t_edge
				if hit_x >= -half_len and hit_x <= half_len:
					best_t = t_edge

	return best_t


func _rebuild_island_grid() -> void:
	_island_cells.clear()
	for idx in range(_islands.size()):
		var isl: Dictionary = _islands[idx]
		var pos: Vector2 = isl.get("pos", Vector2.ZERO)
		var rad: float = float(isl.get("radius", 1.0)) + float(isl.get("half_len", 0.0))
		_insert_aabb(_island_cells, idx, pos - Vector2(rad, rad), pos + Vector2(rad, rad))


func _rebuild_structure_grid() -> void:
	_structure_cells.clear()
	for idx in range(_structures.size()):
		var st: Dictionary = _structures[idx]
		var pos: Vector2 = st["pos"]
		var rad: float = float(st["radius"])
		_insert_aabb(_structure_cells, idx, pos - Vector2(rad, rad), pos + Vector2(rad, rad))


func _insert_aabb(grid: Dictionary, idx: int, min_pt: Vector2, max_pt: Vector2) -> void:
	var c0: Vector2i = _cell_of(min_pt)
	var c1: Vector2i = _cell_of(max_pt)
	for cx in range(c0.x, c1.x + 1):
		for cy in range(c0.y, c1.y + 1):
			var key := Vector2i(cx, cy)
			if not grid.has(key):
				var bucket: Array[int] = []
				grid[key] = bucket
			var arr: Array[int] = grid[key]
			arr.append(idx)


func _query_island_indices(center: Vector2, radius: float) -> Array[int]:
	var extent := Vector2(radius, radius)
	return _query_aabb(_island_cells, center - extent, center + extent)


func _query_island_indices_aabb(min_pt: Vector2, max_pt: Vector2) -> Array[int]:
	return _query_aabb(_island_cells, min_pt, max_pt)


func _query_structure_indices(center: Vector2, radius: float) -> Array[int]:
	var extent := Vector2(radius, radius)
	return _query_aabb(_structure_cells, center - extent, center + extent)


func _query_aabb(grid: Dictionary, min_pt: Vector2, max_pt: Vector2) -> Array[int]:
	var out: Array[int] = []
	var seen: Dictionary = {}
	var c0: Vector2i = _cell_of(min_pt)
	var c1: Vector2i = _cell_of(max_pt)
	for cx in range(c0.x, c1.x + 1):
		for cy in range(c0.y, c1.y + 1):
			var key := Vector2i(cx, cy)
			if not grid.has(key):
				continue
			var bucket: Array[int] = grid[key]
			for idx in bucket:
				if not seen.has(idx):
					seen[idx] = true
					out.append(idx)
	return out


func _cell_of(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / CELL_SIZE), floori(p.y / CELL_SIZE))
