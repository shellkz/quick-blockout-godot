@tool
class_name CSGMirror3D
extends "res://scripts/csg/csg_derived_3d.gd"
## Combines its children with their mirror images across one or more axis planes.

## Axes to mirror along. Each extra axis doubles the number of shapes.
@export_flags("X", "Y", "Z") var axes: int = 1


## Adds one mirrored copy of the children per reflection.
func _add_derived(to: Node, mirror: Transform3D, override: Material) -> void:
	for reflection in _reflections(axes):
		var side := CSGCombiner3D.new()
		_add_child_copies(self, side, mirror * reflection, override)
		to.add_child(side)


func _describe_settings() -> Array:
	return [axes]


## Returns one reflection for every combination of the given axes.
static func _reflections(mirror_axes: int) -> Array[Transform3D]:
	var result: Array[Transform3D] = []
	for combination in range(1, 8):
		if combination & mirror_axes != combination:
			continue
		var scaling := Vector3.ONE
		for i in 3:
			if combination & (1 << i):
				scaling[i] = -1.0
		result.append(Transform3D(Basis.from_scale(scaling), Vector3.ZERO))
	return result
