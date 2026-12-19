@tool
class_name CSGPaint3D
extends "res://scripts/csg/csg_derived_3d.gd"
## Changes the material of the part of a body that lies inside a region. The shape stays the same.
##
## The first child is the body. The second child is the region, and its operation must be Subtraction.

## How far the painted part reaches past the region, in meters.
const OVERLAP := 0.0001

## Material of the painted part.
@export var material: Material


## Adds the part of the body inside the region, with the paint material.
func _add_derived(to: Node, mirror: Transform3D, override: Material) -> void:
	var shapes := _shapes()
	if shapes.size() != 2:
		return
	var paint := override if override != null else material
	var painted := CSGCombiner3D.new()
	painted.add_child(_copy(shapes[0], mirror, paint))
	var region := _copy(shapes[1], mirror, paint)
	region.operation = OPERATION_INTERSECTION
	# Let the painted part overlap the rest of the body. If they only touched, rounding
	# errors would keep the faces between them from merging, and leave walls inside the body.
	_grow(region, OVERLAP)
	painted.add_child(region)
	to.add_child(painted)


func _add_contents(to: Node, mirror: Transform3D, override: Material) -> void:
	var shapes := _shapes()
	if override != null and shapes.size() == 2:
		# Everything gets the same material, so the paint makes no difference.
		# Skipping it keeps nested paints from doubling the work at every level.
		to.add_child(_copy(shapes[0], mirror, override))
	else:
		super(to, mirror, override)


func _describe_settings() -> Array:
	return [material.get_instance_id() if material != null else 0]


func _shapes() -> Array[Node]:
	return get_children().filter(func(child: Node) -> bool: return child is CSGShape3D)


## Moves the faces of a copied shape outward by distance, or inward if distance is negative.
static func _grow(shape: CSGShape3D, distance: float) -> void:
	if shape is CSGMesh3D:
		if shape.mesh == null:
			return
		var bounds: AABB = shape.mesh.get_aabb()
		var scaling := Vector3.ONE
		for i in 3:
			if bounds.size[i] > absf(distance) * 4.0:
				scaling[i] += 2.0 * distance / bounds.size[i]
		var center := bounds.get_center()
		shape.transform *= Transform3D(Basis.from_scale(scaling), center - center * scaling)
		return
	for i in shape.get_child_count():
		var child: CSGShape3D = shape.get_child(i)
		# The region grows where a shape cut out of it shrinks.
		var is_cut := i > 0 and child.operation == OPERATION_SUBTRACTION
		_grow(child, -distance if is_cut else distance)
