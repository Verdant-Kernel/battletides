@tool
class_name VisibilityFilter
extends RefCounted
## Team visibility filter for WorldSnapshot -> TeamSnapshot conversion.
## v0.1 uses full-world pass-through while preserving the clean v0.2 fog-of-war seam.


func filter_snapshot(world: WorldState.WorldSnapshot, team_id: int) -> WorldState.TeamSnapshot:
	## Filters an authoritative WorldSnapshot for the given team_id.
	return WorldState.TeamSnapshot.from_full_world(world, team_id)


static func filter(world: WorldState.WorldSnapshot, team_id: int) -> WorldState.TeamSnapshot:
	## Static convenience helper for filtering a WorldSnapshot into a TeamSnapshot.
	return WorldState.TeamSnapshot.from_full_world(world, team_id)
