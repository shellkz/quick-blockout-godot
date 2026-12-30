@tool
class_name ExtrudeMesh
extends PrimitiveMesh
## Flat outline in the xy plane, made thick along z.
##
## The outline points are used as they are; the thickness is centered, from z = -depth/2 to depth/2.

const Util = preload("res://scripts/csg/polygon_mesh_util.gd")

## Outline points, in order around it, clockwise or counter-clockwise. It must not cross itself.
@export var polygon := PackedVector2Array([Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5)]):
	set(value):
		polygon = value
		request_update()
## Thickness along z.
@export var depth := 1.0:
	set(value):
		depth = value
		request_update()


func _create_mesh_array() -> Array:
	var points := Util.counter_clockwise(polygon)
	var front := depth / 2.0
	var back := -depth / 2.0
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()

	var triangles := Geometry2D.triangulate_polygon(points)
	for i in range(0, triangles.size(), 3):
		var a := points[triangles[i]]
		var b := points[triangles[i + 1]]
		var c := points[triangles[i + 2]]
		Util.add_triangle(vertices, normals, _at(a, front), _at(b, front), _at(c, front), Vector3.BACK)
		Util.add_triangle(vertices, normals, _at(a, back), _at(b, back), _at(c, back), Vector3.FORWARD)

	for i in points.size():
		var p := points[i]
		var q := points[(i + 1) % points.size()]
		# The points go counter-clockwise, so the outside of each edge is on its right.
		var outward := Vector3(q.y - p.y, p.x - q.x, 0.0)
		Util.add_triangle(vertices, normals, _at(p, front), _at(q, front), _at(q, back), outward)
		Util.add_triangle(vertices, normals, _at(p, front), _at(q, back), _at(p, back), outward)

	return Util.to_arrays(vertices, normals)


func _at(point: Vector2, z: float) -> Vector3:
	return Vector3(point.x, point.y, z)
