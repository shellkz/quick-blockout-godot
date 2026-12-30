@tool
class_name SpinMesh
extends PrimitiveMesh
## Outline turned about the y axis.
##
## In the outline, x is the distance from the axis and y is the height. Turning starts at +x and goes
## counter-clockwise seen from above; a part turn closes its two ends with the outline.

const Util = preload("res://scripts/csg/polygon_mesh_util.gd")

## Outline of the cross-section, in order around it, with x of 0 or more. It must not cross itself.
@export var polygon := PackedVector2Array([Vector2(0, 0), Vector2(0.5, 0), Vector2(0.5, 1), Vector2(0, 1)]):
	set(value):
		polygon = value
		request_update()
## How far to turn, in degrees.
@export_range(0.1, 360.0) var degrees := 360.0:
	set(value):
		degrees = value
		request_update()
## Number of sides for a full turn; a part turn uses its share.
@export_range(3, 128) var segments := 12:
	set(value):
		segments = value
		request_update()


func _create_mesh_array() -> Array:
	var profile := Util.counter_clockwise(polygon)
	var full := is_equal_approx(degrees, 360.0)
	var steps := segments if full else maxi(ceili(segments * degrees / 360.0), 1)
	var total := deg_to_rad(degrees)

	var rings: Array[PackedVector3Array] = []
	for i in steps + 1:
		var ring := PackedVector3Array()
		for p in profile:
			ring.append(_turned(p, total * i / steps))
		rings.append(ring)

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	for i in steps:
		var a := rings[i]
		var b := rings[i + 1]
		var middle := total * (i + 0.5) / steps
		for j in profile.size():
			var next := (j + 1) % profile.size()
			var p := profile[j]
			var q := profile[next]
			# The outline goes counter-clockwise, so the outside of each edge is on its right.
			var outward := _turned(Vector2(q.y - p.y, 0.0), middle) + Vector3(0.0, p.x - q.x, 0.0)
			# Triangles at points on the axis collapse and are skipped.
			Util.add_triangle(vertices, normals, a[j], a[next], b[next], outward)
			Util.add_triangle(vertices, normals, a[j], b[next], b[j], outward)

	if not full:
		var triangles := Geometry2D.triangulate_polygon(profile)
		var start_outward := Vector3.BACK
		var end_outward := Vector3.FORWARD.rotated(Vector3.UP, total)
		for i in range(0, triangles.size(), 3):
			var first := rings[0]
			var last := rings[steps]
			var t := [triangles[i], triangles[i + 1], triangles[i + 2]]
			Util.add_triangle(vertices, normals, first[t[0]], first[t[1]], first[t[2]], start_outward)
			Util.add_triangle(vertices, normals, last[t[0]], last[t[1]], last[t[2]], end_outward)

	return Util.to_arrays(vertices, normals)


## Returns the outline point turned by angle about the y axis, from +x toward -z.
func _turned(point: Vector2, angle: float) -> Vector3:
	return Vector3(point.x, point.y, 0.0).rotated(Vector3.UP, angle)
