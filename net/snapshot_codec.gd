@tool
class_name SnapshotCodec
extends RefCounted
## Binary StreamPeerBuffer codec for ENet multiplayer packets.
## Strictly avoids var_to_bytes() on Dictionaries; uses explicit little-endian fixed-width packing.

const EVENT_PROJECTILE_SPAWN: int = 1
const EVENT_COMBAT_DAMAGE: int = 2
const EVENT_ABILITY_CAST: int = 3
const EVENT_SHOP_ACTION: int = 4
const EVENT_LOBBY_UPDATE: int = 5
const EVENT_LOBBY_REQUEST: int = 6
const EVENT_MATCH_START: int = 7
const EVENT_MATCH_END: int = 8
const EVENT_REMATCH_RETURN_LOBBY: int = 9

const POS_SCALE: float = 100.0
const VEL_SCALE: float = 100.0
const HEADING_SCALE: float = 10000.0
const TIME_DS_SCALE: float = 10.0

const INPUT_PACKET_BYTES: int = 10
const SNAPSHOT_HEADER_BYTES: int = 8
const SHIP_STRIDE_BYTES: int = 28
const CREEP_STRIDE_BYTES: int = 10
const STRUCT_STRIDE_BYTES: int = 4

static var _cached_structure_meta: Dictionary = {}


static func encode_input(cmd: PlayerCommand) -> PackedByteArray:
	## Packs a PlayerCommand into 10 bytes:
	## seq(u32), steer_x(s8), steer_y(s8), aim_x(s8), aim_y(s8), ability_mask(u8), reserved(u8).
	var peer := StreamPeerBuffer.new()
	peer.big_endian = false

	var seq_val: int = 0
	var steer := Vector2.ZERO
	var aim := Vector2.ZERO
	var mask_val: int = 0
	if cmd != null:
		seq_val = maxi(0, cmd.seq)
		steer = cmd.steer_vec.limit_length(1.0)
		aim = cmd.aim_vec.limit_length(1.0)
		mask_val = clampi(cmd.ability_mask, 0, 255)

	peer.put_u32(seq_val)
	peer.put_8(clampi(roundi(steer.x * 127.0), -127, 127))
	peer.put_8(clampi(roundi(steer.y * 127.0), -127, 127))
	peer.put_8(clampi(roundi(aim.x * 127.0), -127, 127))
	peer.put_8(clampi(roundi(aim.y * 127.0), -127, 127))
	peer.put_u8(mask_val)
	peer.put_u8(0)
	return peer.data_array


static func decode_input(bytes: PackedByteArray) -> PlayerCommand:
	## Unpacks a 10-byte ClientInputPacket into a PlayerCommand.
	if bytes.size() < INPUT_PACKET_BYTES:
		return PlayerCommand.new()

	var peer := StreamPeerBuffer.new()
	peer.big_endian = false
	peer.data_array = bytes

	var seq_val: int = peer.get_u32()
	var sx: float = float(peer.get_8()) / 127.0
	var sy: float = float(peer.get_8()) / 127.0
	var ax: float = float(peer.get_8()) / 127.0
	var ay: float = float(peer.get_8()) / 127.0
	var mask_val: int = peer.get_u8()
	var _reserved: int = peer.get_u8()

	return PlayerCommand.new(seq_val, Vector2(sx, sy), Vector2(ax, ay), mask_val)


static func encode_snapshot(snap: WorldState.TeamSnapshot) -> PackedByteArray:
	## Packs a TeamSnapshot into compact binary bytes (~383 B for 6 ships + 18 creeps + 6 structures).
	var peer := StreamPeerBuffer.new()
	peer.big_endian = false

	if snap == null:
		peer.put_u32(0)
		peer.put_u16(0)
		peer.put_u8(GameConstants.MATCH_LOBBY)
		peer.put_u8(GameConstants.TEAM_NONE)
		peer.put_u8(0)
		peer.put_u8(0)
		peer.put_u8(0)
		return peer.data_array

	# Header: 8 B
	peer.put_u32(maxi(0, snap.tick))
	peer.put_u16(clampi(roundi(snap.match_time * TIME_DS_SCALE), 0, 65535))
	peer.put_u8(clampi(snap.match_phase, 0, 255))
	peer.put_u8(clampi(snap.winner_team, 0, 255))

	# Ships: 1 B count + 28 B / ship
	var ship_count: int = mini(snap.ships.size(), 255)
	peer.put_u8(ship_count)
	for i in range(ship_count):
		var s: Dictionary = snap.ships[i]
		var ship_id: int = clampi(int(s.get("id", 0)), 0, 255)
		var team: int = clampi(int(s.get("team", GameConstants.TEAM_NONE)), 0, 3)
		var hull_id: int = clampi(int(s.get("hull_id", GameConstants.HULL_SLOOP)), 0, 1)
		var is_bot: int = 1 if bool(s.get("is_bot", false)) else 0
		var alive: int = 1 if bool(s.get("alive", true)) else 0
		var docked: int = 1 if bool(s.get("docked", false)) else 0
		var flags: int = team | (hull_id << 2) | (is_bot << 3) | (alive << 4) | (docked << 5)

		var pos: Vector2 = s.get("pos", Vector2.ZERO) as Vector2
		var vel: Vector2 = s.get("vel", Vector2.ZERO) as Vector2
		var heading: float = wrapf(float(s.get("heading", 0.0)), -PI, PI)
		var hp_f: float = float(s.get("hp", 0.0))
		var hp_i: int = clampi(roundi(hp_f), 0, 65535)
		if alive == 1 and hp_f > 0.0 and hp_i == 0:
			hp_i = 1
		var gold_i: int = clampi(int(s.get("gold", 0)), 0, 65535)
		var weapons: Array = s.get("weapons", [])
		var hull_cd_ds: int = clampi(roundi(float(s.get("hull_cd", 0.0)) * TIME_DS_SCALE), 0, 255)
		var recall_cd_ds: int = clampi(roundi(float(s.get("recall_cd", 0.0)) * TIME_DS_SCALE), 0, 255)
		var recall_ch_ds: int = clampi(roundi(float(s.get("recall_channel", 0.0)) * TIME_DS_SCALE), 0, 255)
		var slow_t: float = float(s.get("slow_t", 0.0))
		var slow_pct: float = float(s.get("slow_pct", 0.0)) if slow_t > 0.0 else 0.0
		var slow_u8: int = clampi(roundi(slow_pct * 255.0), 0, 255)
		if slow_t > 0.0 and slow_pct > 0.0 and slow_u8 == 0:
			slow_u8 = 1
		var respawn_ds: int = clampi(roundi(float(s.get("respawn_t", 0.0)) * TIME_DS_SCALE), 0, 255)
		var kills_u8: int = clampi(int(s.get("kills", 0)), 0, 255)
		var deaths_u8: int = clampi(int(s.get("deaths", 0)), 0, 255)
		var assists_u8: int = clampi(int(s.get("assists", 0)), 0, 255)

		peer.put_u8(ship_id)
		peer.put_u8(flags)
		peer.put_u16(clampi(roundi(pos.x * POS_SCALE), 0, 65535))
		peer.put_u16(clampi(roundi(pos.y * POS_SCALE), 0, 65535))
		peer.put_16(clampi(roundi(vel.x * VEL_SCALE), -32767, 32767))
		peer.put_16(clampi(roundi(vel.y * VEL_SCALE), -32767, 32767))
		peer.put_16(clampi(roundi(heading * HEADING_SCALE), -31416, 31416))
		peer.put_u16(hp_i)
		peer.put_u16(gold_i)
		for w_idx in range(GameConstants.MAX_WEAPON_SLOTS):
			var wid: int = clampi(int(weapons[w_idx]), 0, 255) if w_idx < weapons.size() else GameConstants.WEAPON_NONE
			peer.put_u8(wid)
		peer.put_u8(hull_cd_ds)
		peer.put_u8(recall_cd_ds)
		peer.put_u8(recall_ch_ds)
		peer.put_u8(slow_u8)
		peer.put_u8(respawn_ds)
		peer.put_u8(kills_u8)
		peer.put_u8(deaths_u8)
		peer.put_u8(assists_u8)

	# Creeps: 1 B count + 10 B / creep
	var creep_count: int = mini(snap.creeps.size(), 255)
	peer.put_u8(creep_count)
	for i in range(creep_count):
		var c: Dictionary = snap.creeps[i]
		var cid: int = clampi(int(c.get("id", 0)), 0, 65535)
		var cteam: int = clampi(int(c.get("team", GameConstants.TEAM_CORAL)), 0, 3)
		var clane: int = clampi(int(c.get("lane", GameConstants.LANE_NORTH)), 0, 1)
		var team_lane: int = cteam | (clane << 2)
		var cpos: Vector2 = c.get("pos", Vector2.ZERO) as Vector2
		var cheading: float = wrapf(float(c.get("heading", 0.0)), -PI, PI)
		var chp_f: float = float(c.get("hp", GameConstants.CREEP_MAX_HP))
		var chp_u8: int = clampi(roundi(chp_f), 0, 255)
		if chp_f > 0.0 and chp_u8 == 0:
			chp_u8 = 1

		peer.put_u16(cid)
		peer.put_u8(team_lane)
		peer.put_u16(clampi(roundi(cpos.x * POS_SCALE), 0, 65535))
		peer.put_u16(clampi(roundi(cpos.y * POS_SCALE), 0, 65535))
		peer.put_16(clampi(roundi(cheading * HEADING_SCALE), -31416, 31416))
		peer.put_u8(chp_u8)

	# Structures: 1 B count + 4 B / structure
	var struct_count: int = mini(snap.structures.size(), 255)
	peer.put_u8(struct_count)
	for i in range(struct_count):
		var st: Dictionary = snap.structures[i]
		var st_id: int = clampi(int(st.get("id", 0)), 0, 255)
		var st_hp_f: float = float(st.get("hp", 0.0))
		var st_hp_u16: int = clampi(roundi(st_hp_f), 0, 65535)
		if st_hp_f > 0.0 and st_hp_u16 == 0:
			st_hp_u16 = 1
		var st_team: int = clampi(int(st.get("team", GameConstants.TEAM_NONE)), 0, 3)
		var st_kind: int = clampi(int(st.get("kind", GameConstants.STRUCT_TOWER)), 0, 3)
		var raw_lane: int = int(st.get("lane", -1))
		var st_lane_enc: int = 2 if raw_lane < 0 else clampi(raw_lane, 0, 1)
		var st_alive: int = 1 if st_hp_f > 0.0 else 0
		var st_flags: int = st_team | (st_kind << 2) | (st_lane_enc << 4) | (st_alive << 6)

		peer.put_u8(st_id)
		peer.put_u16(st_hp_u16)
		peer.put_u8(st_flags)

	return peer.data_array


static func decode_snapshot(bytes: PackedByteArray, team_id: int = GameConstants.TEAM_NONE) -> WorldState.TeamSnapshot:
	## Unpacks a binary WorldSnapshotPacket into a TeamSnapshot.
	var snap := WorldState.TeamSnapshot.new()
	snap.team_id = team_id
	if bytes.size() < SNAPSHOT_HEADER_BYTES + 3:
		return snap

	var peer := StreamPeerBuffer.new()
	peer.big_endian = false
	peer.data_array = bytes

	snap.tick = peer.get_u32()
	snap.match_time = float(peer.get_u16()) / TIME_DS_SCALE
	snap.match_phase = peer.get_u8()
	snap.winner_team = peer.get_u8()

	if peer.get_available_bytes() < 1:
		return snap
	var ship_count: int = peer.get_u8()
	for _i in range(ship_count):
		if peer.get_available_bytes() < SHIP_STRIDE_BYTES:
			break
		var ship_id: int = peer.get_u8()
		var flags: int = peer.get_u8()
		var team: int = flags & 0x03
		var hull_id: int = (flags >> 2) & 0x01
		var is_bot: bool = ((flags >> 3) & 0x01) != 0
		var alive: bool = ((flags >> 4) & 0x01) != 0
		var docked: bool = ((flags >> 5) & 0x01) != 0

		var pos := Vector2(float(peer.get_u16()) / POS_SCALE, float(peer.get_u16()) / POS_SCALE)
		var vel := Vector2(float(peer.get_16()) / VEL_SCALE, float(peer.get_16()) / VEL_SCALE)
		var heading: float = float(peer.get_16()) / HEADING_SCALE
		var hp: float = float(peer.get_u16())
		var gold: int = peer.get_u16()
		var weapons: Array[int] = [
			peer.get_u8(),
			peer.get_u8(),
			peer.get_u8(),
			peer.get_u8(),
		]
		var hull_cd: float = float(peer.get_u8()) / TIME_DS_SCALE
		var recall_cd: float = float(peer.get_u8()) / TIME_DS_SCALE
		var recall_channel: float = float(peer.get_u8()) / TIME_DS_SCALE
		var slow_u8: int = peer.get_u8()
		var slow_pct: float = float(slow_u8) / 255.0
		var slow_t: float = 0.5 if slow_u8 > 0 else 0.0
		var respawn_t: float = float(peer.get_u8()) / TIME_DS_SCALE
		var kills: int = peer.get_u8()
		var deaths: int = peer.get_u8()
		var assists: int = peer.get_u8()

		var hull_spec: Dictionary = GameConstants.get_hull(hull_id)
		var max_hp: float = float(hull_spec.get("max_hp", 900.0))

		snap.ships.append({
			"id": ship_id,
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
			"gold": gold,
			"kills": kills,
			"deaths": deaths,
			"assists": assists,
			"weapons": weapons,
			"weapon_cds": [0.0, 0.0, 0.0, 0.0],
			"hull_cd": hull_cd,
			"recall_cd": recall_cd,
			"recall_channel": recall_channel,
			"slow_pct": slow_pct,
			"slow_t": slow_t,
		})

	if peer.get_available_bytes() < 1:
		return snap
	var creep_count: int = peer.get_u8()
	for _i in range(creep_count):
		if peer.get_available_bytes() < CREEP_STRIDE_BYTES:
			break
		var cid: int = peer.get_u16()
		var team_lane: int = peer.get_u8()
		var cteam: int = team_lane & 0x03
		var clane: int = (team_lane >> 2) & 0x01
		var cpos := Vector2(float(peer.get_u16()) / POS_SCALE, float(peer.get_u16()) / POS_SCALE)
		var cheading: float = float(peer.get_16()) / HEADING_SCALE
		var chp: float = float(peer.get_u8())

		snap.creeps.append({
			"id": cid,
			"team": cteam,
			"lane": clane,
			"pos": cpos,
			"vel": Vector2.ZERO,
			"heading": cheading,
			"hp": chp,
			"max_hp": GameConstants.CREEP_MAX_HP,
		})

	if peer.get_available_bytes() < 1:
		return snap
	var struct_count: int = peer.get_u8()
	var meta_map: Dictionary = _get_structure_meta_map()
	for _i in range(struct_count):
		if peer.get_available_bytes() < STRUCT_STRIDE_BYTES:
			break
		var st_id: int = peer.get_u8()
		var st_hp: float = float(peer.get_u16())
		var st_flags: int = peer.get_u8()
		var st_team: int = st_flags & 0x03
		var st_kind: int = (st_flags >> 2) & 0x03
		var st_lane_enc: int = (st_flags >> 4) & 0x03
		var st_lane: int = -1 if st_lane_enc == 2 else st_lane_enc

		var meta: Dictionary = meta_map.get(st_id, {})
		var st_pos: Vector2 = meta.get("pos", Vector2.ZERO)
		var fallback_max_hp: float = GameConstants.STRONGHOLD_MAX_HP if st_kind == GameConstants.STRUCT_STRONGHOLD else GameConstants.TOWER_MAX_HP
		var st_max_hp: float = float(meta.get("max_hp", fallback_max_hp))

		snap.structures.append({
			"id": st_id,
			"team": st_team,
			"kind": st_kind,
			"lane": st_lane,
			"pos": st_pos,
			"hp": st_hp,
			"max_hp": st_max_hp,
		})

	return snap


static func encode_event(kind: int, payload: Dictionary) -> PackedByteArray:
	## Packs a reliable Ch 2/3 event packet via StreamPeerBuffer.
	var peer := StreamPeerBuffer.new()
	peer.big_endian = false
	peer.put_u8(clampi(kind, 0, 255))

	match kind:
		EVENT_PROJECTILE_SPAWN:
			var origin: Vector2 = payload.get("origin", Vector2.ZERO) as Vector2
			var vot: Vector2 = payload.get("vel_or_target", Vector2.ZERO) as Vector2
			var chain: Vector2 = payload.get("chain_target", Vector2(-1.0, -1.0)) as Vector2
			peer.put_u32(maxi(0, int(payload.get("proj_id", 0))))
			peer.put_u8(clampi(int(payload.get("team", GameConstants.TEAM_NONE)), 0, 255))
			peer.put_u8(clampi(int(payload.get("proj_kind", GameConstants.WEAPON_CANNON)), 0, 255))
			peer.put_u16(clampi(roundi(origin.x * POS_SCALE), 0, 65535))
			peer.put_u16(clampi(roundi(origin.y * POS_SCALE), 0, 65535))
			peer.put_16(clampi(roundi(vot.x * POS_SCALE), -32767, 32767))
			peer.put_16(clampi(roundi(vot.y * POS_SCALE), -32767, 32767))
			peer.put_u16(clampi(roundi(float(payload.get("flight_t", 0.0)) * POS_SCALE), 0, 65535))
			peer.put_16(clampi(roundi(chain.x * POS_SCALE), -32767, 32767))
			peer.put_16(clampi(roundi(chain.y * POS_SCALE), -32767, 32767))

		EVENT_COMBAT_DAMAGE:
			var dpos: Vector2 = payload.get("pos", Vector2.ZERO) as Vector2
			peer.put_u16(clampi(int(payload.get("target_id", 0)), 0, 65535))
			peer.put_u16(clampi(int(payload.get("source_id", 0)), 0, 65535))
			peer.put_u16(clampi(roundi(float(payload.get("dmg_hp", 0.0))), 0, 65535))
			peer.put_u8(clampi(int(payload.get("status_flags", 0)), 0, 255))
			peer.put_u16(clampi(int(payload.get("kill_bounty", 0)), 0, 65535))
			peer.put_u16(clampi(roundi(dpos.x * POS_SCALE), 0, 65535))
			peer.put_u16(clampi(roundi(dpos.y * POS_SCALE), 0, 65535))

		EVENT_ABILITY_CAST:
			var aorig: Vector2 = payload.get("origin", Vector2.ZERO) as Vector2
			var atarg: Vector2 = payload.get("target", Vector2.ZERO) as Vector2
			peer.put_u8(clampi(int(payload.get("ship_id", 0)), 0, 255))
			peer.put_u8(clampi(int(payload.get("ability_id", 0)), 0, 255))
			peer.put_u16(clampi(roundi(aorig.x * POS_SCALE), 0, 65535))
			peer.put_u16(clampi(roundi(aorig.y * POS_SCALE), 0, 65535))
			peer.put_16(clampi(roundi(atarg.x * POS_SCALE), -32768, 32767))
			peer.put_16(clampi(roundi(atarg.y * POS_SCALE), -32768, 32767))

		EVENT_SHOP_ACTION:
			peer.put_u8(clampi(int(payload.get("action_type", 0)), 0, 255))
			peer.put_8(clampi(int(payload.get("slot_idx", 0)), -128, 127))
			peer.put_u8(clampi(int(payload.get("item_id", 0)), 0, 255))
			peer.put_u32(0)

		EVENT_LOBBY_UPDATE:
			var match_size: int = clampi(int(payload.get("match_size", 2)), 2, 3)
			var fill_bots: int = 1 if bool(payload.get("fill_bots", true)) else 0
			var roster: Array = payload.get("roster", [])
			var count: int = mini(roster.size(), 255)
			peer.put_u8(match_size)
			peer.put_u8(fill_bots)
			peer.put_u8(count)
			for i in range(count):
				var entry: Dictionary = roster[i]
				peer.put_32(int(entry.get("peer_id", 0)))
				peer.put_u8(clampi(int(entry.get("ship_id", 0)), 0, 255))
				peer.put_u8(clampi(int(entry.get("team", GameConstants.TEAM_CORAL)), 0, 255))
				peer.put_u8(clampi(int(entry.get("hull_id", GameConstants.HULL_SLOOP)), 0, 255))
				peer.put_u8(1 if bool(entry.get("is_bot", false)) else 0)
				peer.put_u8(1 if bool(entry.get("is_host", false)) else 0)
				_put_short_string(peer, String(entry.get("display_name", "Captain")))

		EVENT_LOBBY_REQUEST:
			peer.put_u8(clampi(int(payload.get("team", GameConstants.TEAM_CORAL)), 0, 255))
			peer.put_u8(clampi(int(payload.get("hull_id", GameConstants.HULL_SLOOP)), 0, 255))
			_put_short_string(peer, String(payload.get("display_name", "Sailor")))

		EVENT_MATCH_START:
			var ms_size: int = clampi(int(payload.get("match_size", 2)), 2, 3)
			var ms_bots: int = 1 if bool(payload.get("fill_bots", true)) else 0
			var players: Array = payload.get("players", [])
			var pcount: int = mini(players.size(), 255)
			peer.put_u8(ms_size)
			peer.put_u8(ms_bots)
			peer.put_u8(pcount)
			for i in range(pcount):
				var p: Dictionary = players[i]
				peer.put_32(int(p.get("peer_id", 0)))
				peer.put_u8(clampi(int(p.get("id", p.get("ship_id", 0))), 0, 255))
				peer.put_u8(clampi(int(p.get("team", GameConstants.TEAM_CORAL)), 0, 255))
				peer.put_u8(clampi(int(p.get("hull_id", GameConstants.HULL_SLOOP)), 0, 255))
				peer.put_u8(1 if bool(p.get("is_bot", false)) else 0)
				peer.put_u8(clampi(int(p.get("slot_idx", 0)), 0, 255))
				_put_short_string(peer, String(p.get("display_name", "Captain")))

		EVENT_MATCH_END:
			peer.put_u8(clampi(int(payload.get("winner_team", GameConstants.TEAM_NONE)), 0, 255))
			peer.put_u16(clampi(roundi(float(payload.get("match_time", 0.0)) * TIME_DS_SCALE), 0, 65535))

		EVENT_REMATCH_RETURN_LOBBY:
			peer.put_u8(clampi(int(payload.get("action", 0)), 0, 255))

		_:
			pass

	return peer.data_array


static func decode_event(bytes: PackedByteArray) -> Dictionary:
	## Unpacks a reliable Ch 2/3 event packet into {kind: int, payload: Dictionary}.
	if bytes.is_empty():
		return {"kind": 0, "payload": {}}

	var peer := StreamPeerBuffer.new()
	peer.big_endian = false
	peer.data_array = bytes

	var kind: int = peer.get_u8()
	var payload: Dictionary = {}

	match kind:
		EVENT_PROJECTILE_SPAWN:
			if peer.get_available_bytes() >= 20:
				payload["proj_id"] = peer.get_u32()
				payload["team"] = peer.get_u8()
				payload["proj_kind"] = peer.get_u8()
				payload["origin"] = Vector2(float(peer.get_u16()) / POS_SCALE, float(peer.get_u16()) / POS_SCALE)
				payload["vel_or_target"] = Vector2(float(peer.get_16()) / POS_SCALE, float(peer.get_16()) / POS_SCALE)
				payload["flight_t"] = float(peer.get_u16()) / POS_SCALE
				payload["chain_target"] = Vector2(float(peer.get_16()) / POS_SCALE, float(peer.get_16()) / POS_SCALE)

		EVENT_COMBAT_DAMAGE:
			if peer.get_available_bytes() >= 13:
				payload["target_id"] = peer.get_u16()
				payload["source_id"] = peer.get_u16()
				payload["dmg_hp"] = float(peer.get_u16())
				payload["status_flags"] = peer.get_u8()
				payload["kill_bounty"] = peer.get_u16()
				payload["pos"] = Vector2(float(peer.get_u16()) / POS_SCALE, float(peer.get_u16()) / POS_SCALE)

		EVENT_ABILITY_CAST:
			if peer.get_available_bytes() >= 10:
				payload["ship_id"] = peer.get_u8()
				payload["ability_id"] = peer.get_u8()
				payload["origin"] = Vector2(float(peer.get_u16()) / POS_SCALE, float(peer.get_u16()) / POS_SCALE)
				payload["target"] = Vector2(float(peer.get_16()) / POS_SCALE, float(peer.get_16()) / POS_SCALE)

		EVENT_SHOP_ACTION:
			if peer.get_available_bytes() >= 3:
				payload["action_type"] = peer.get_u8()
				payload["slot_idx"] = peer.get_8()
				payload["item_id"] = peer.get_u8()
				if peer.get_available_bytes() >= 4:
					var _res: int = peer.get_u32()

		EVENT_LOBBY_UPDATE:
			if peer.get_available_bytes() >= 3:
				payload["match_size"] = peer.get_u8()
				payload["fill_bots"] = peer.get_u8() != 0
				var count: int = peer.get_u8()
				var roster: Array[Dictionary] = []
				for _i in range(count):
					if peer.get_available_bytes() < 10:
						break
					var pid: int = peer.get_32()
					var sid: int = peer.get_u8()
					var tm: int = peer.get_u8()
					var hid: int = peer.get_u8()
					var is_b: bool = peer.get_u8() != 0
					var is_h: bool = peer.get_u8() != 0
					var dname: String = _get_short_string(peer)
					roster.append({
						"peer_id": pid,
						"ship_id": sid,
						"team": tm,
						"hull_id": hid,
						"is_bot": is_b,
						"is_host": is_h,
						"display_name": dname,
					})
				payload["roster"] = roster

		EVENT_LOBBY_REQUEST:
			if peer.get_available_bytes() >= 3:
				payload["team"] = peer.get_u8()
				payload["hull_id"] = peer.get_u8()
				payload["display_name"] = _get_short_string(peer)

		EVENT_MATCH_START:
			if peer.get_available_bytes() >= 3:
				payload["match_size"] = peer.get_u8()
				payload["fill_bots"] = peer.get_u8() != 0
				var pcount: int = peer.get_u8()
				var players: Array[Dictionary] = []
				for _i in range(pcount):
					if peer.get_available_bytes() < 10:
						break
					var pid: int = peer.get_32()
					var sid: int = peer.get_u8()
					var tm: int = peer.get_u8()
					var hid: int = peer.get_u8()
					var is_b: bool = peer.get_u8() != 0
					var sidx: int = peer.get_u8()
					var dname: String = _get_short_string(peer)
					players.append({
						"peer_id": pid,
						"id": sid,
						"ship_id": sid,
						"team": tm,
						"hull_id": hid,
						"is_bot": is_b,
						"slot_idx": sidx,
						"display_name": dname,
					})
				payload["players"] = players

		EVENT_MATCH_END:
			if peer.get_available_bytes() >= 3:
				payload["winner_team"] = peer.get_u8()
				payload["match_time"] = float(peer.get_u16()) / TIME_DS_SCALE

		EVENT_REMATCH_RETURN_LOBBY:
			if peer.get_available_bytes() >= 1:
				payload["action"] = peer.get_u8()

		_:
			pass

	return {
		"kind": kind,
		"payload": payload,
	}


static func _put_short_string(peer: StreamPeerBuffer, text: String) -> void:
	var utf8: PackedByteArray = text.to_utf8_buffer()
	var n: int = mini(utf8.size(), 32)
	peer.put_u8(n)
	for i in range(n):
		peer.put_u8(utf8[i])


static func _get_short_string(peer: StreamPeerBuffer) -> String:
	if peer.get_available_bytes() < 1:
		return ""
	var n: int = peer.get_u8()
	if n <= 0 or peer.get_available_bytes() < n:
		return ""
	var raw := PackedByteArray()
	raw.resize(n)
	for i in range(n):
		raw[i] = peer.get_u8()
	return raw.get_string_from_utf8()


static func _get_structure_meta_map() -> Dictionary:
	if _cached_structure_meta.is_empty():
		for st in ArenaLayout.get_initial_structures():
			var sid: int = int(st.get("id", 0))
			_cached_structure_meta[sid] = {
				"pos": st.get("pos", Vector2.ZERO),
				"max_hp": float(st.get("max_hp", GameConstants.TOWER_MAX_HP)),
			}
	return _cached_structure_meta
