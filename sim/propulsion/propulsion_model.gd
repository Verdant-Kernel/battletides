@tool
class_name PropulsionModel
extends RefCounted
## Abstract base propulsion model for BATTLETIDES simulation ships.
## Subclasses implement pure steering, inertia, and position integration without scene-tree dependencies.


@warning_ignore("unused_parameter")
func step(ship: ShipState, cmd: PlayerCommand, dt: float) -> void:
	## Advances ship heading, velocity, and position for a single fixed simulation step.
	pass
