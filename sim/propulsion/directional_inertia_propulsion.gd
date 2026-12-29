@tool
class_name DirectionalInertiaPropulsion
extends PropulsionModel
## GDD directional inertia propulsion model with hull-local lateral damping and forward drag.
##
## Decomposes world velocity into hull-local forward and lateral axes after turning so:
## - Zephyr Sloop (lateral_damping = 2.2 /s, forward_drag = 0.65 /s) carves turns with
##   moderate inertia and receives +20% turn authority on sharp (> 90 deg) reversals.
## - Ironclad Brig (lateral_damping = 0.8 /s, forward_drag = 0.40 /s) carries heavy
##   sideways drift and long coasting momentum through turns and throttle release.


func step(ship: ShipState, cmd: PlayerCommand, dt: float) -> void:
	if ship == null or not ship.alive or dt <= 0.0:
		return

	var hull: Dictionary = GameConstants.get_hull(ship.hull_id)
	var top_speed: float = float(hull.get("top_speed", 13.5))
	var accel: float = float(hull.get("accel", 9.0))
	var turn_rate_deg: float = float(hull.get("turn_rate_deg", 165.0))
	var lateral_damping: float = float(hull.get("lateral_damping", 2.2))
	var forward_drag: float = float(hull.get("forward_drag", 0.65))
	var passive_turn_rev_mult: float = float(hull.get("passive_turn_rev_mult", 1.0))

	var speed_mult: float = ship.get_speed_multiplier()
	var max_speed: float = top_speed * speed_mult

	# Active Gale Surge dash overrides normal steering and acceleration.
	if ship.dash_t > 0.0:
		var dash_step: float = minf(dt, ship.dash_t)
		var dash_dir: Vector2 = ship.dash_dir.normalized() if ship.dash_dir.length_squared() > 1e-8 else Vector2.from_angle(ship.heading)
		ship.vel = dash_dir * ship.dash_speed
		ship.pos += ship.vel * dash_step
		ship.dash_t = maxf(0.0, ship.dash_t - dt)
		if ship.dash_t <= 0.0:
			ship.vel = dash_dir * minf(ship.dash_speed, max_speed)
			var rem_dt: float = dt - dash_step
			if rem_dt > 0.0:
				ship.pos += ship.vel * rem_dt
		return

	# Check steering deadzone; channeling Harbor Recall zeroes throttle so the ship coasts.
	var steer: Vector2 = Vector2.ZERO
	if cmd != null and ship.recall_channel <= 0.0:
		var raw_steer: Vector2 = cmd.steer_vec.limit_length(1.0)
		if raw_steer.length() >= GameConstants.STEER_DEADZONE:
			steer = raw_steer

	var is_throttled: bool = steer.length_squared() > 0.0

	# Rotate heading toward desired steer vector before projecting velocity so turns induce drift.
	if is_throttled:
		var target_angle: float = steer.angle()
		var angle_diff: float = angle_difference(ship.heading, target_angle)
		var turn_mult: float = passive_turn_rev_mult if absf(angle_diff) > PI * 0.5 else 1.0
		var max_turn: float = deg_to_rad(turn_rate_deg) * turn_mult * dt
		if absf(angle_diff) <= max_turn:
			ship.heading = target_angle
		else:
			ship.heading += signf(angle_diff) * max_turn
		ship.heading = wrapf(ship.heading, -PI, PI)

	# Decompose world velocity into the current hull-local forward and lateral components.
	var forward: Vector2 = Vector2.from_angle(ship.heading)
	var right: Vector2 = Vector2(-forward.y, forward.x)
	var v_fwd: float = ship.vel.dot(forward)
	var v_lat: float = ship.vel.dot(right)

	# Exponentially damp lateral slip every tick.
	v_lat *= exp(-lateral_damping * dt)

	if is_throttled:
		var throttle: float = steer.length()
		v_fwd += accel * throttle * speed_mult * dt
		v_fwd = clampf(v_fwd, -max_speed, max_speed)
	else:
		# Coast smoothly with exponential forward hydrodynamic drag.
		v_fwd *= exp(-forward_drag * dt)

	ship.vel = forward * v_fwd + right * v_lat
	if ship.vel.length_squared() > max_speed * max_speed:
		ship.vel = ship.vel.normalized() * max_speed

	ship.pos += ship.vel * dt
