@tool
class_name ExtrudeMesh
extends PrimitiveMesh
## Flat outline in the xy plane, made thick along z.
##
## The outline points are used as they are; the thickness is centered, from z = -depth/2 to depth/2.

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
	var points := polygon.duplicate()
	if _signed_area(points) < 0.0:
		points.reverse()
	var front := depth / 2.0
	var back := -depth / 2.0
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()

	var triangles := Geometry2D.triangulate_polygon(points)
	for i in range(0, triangles.size(), 3):
		var a := points[triangles[i]]
		var b := points[triangles[i + 1]]
		var c := points[triangles[i + 2]]
		_add_triangle(vertices, normals, _at(a, front), _at(b, front), _at(c, front), Vector3.BACK)
		_add_triangle(vertices, normals, _at(a, back), _at(b, back), _at(c, back), Vector3.FORWARD)

	for i in points.size():
		var p := points[i]
		var q := points[(i + 1) % points.size()]
		# The points go counter-clockwise, so the outside of each edge is on its right.
		var outward := Vector3(q.y - p.y, p.x - q.x, 0.0)
		_add_triangle(vertices, normals, _at(p, front), _at(q, front), _at(q, back), outward)
		_add_triangle(vertices, normals, _at(p, front), _at(q, back), _at(p, back), outward)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(range(vertices.size()))
	return arrays


func _at(point: Vector2, z: float) -> Vector3:
	return Vector3(point.x, point.y, z)


## Adds a triangle facing outward, the side Godot draws, with a flat normal.
func _add_triangle(
	vertices: PackedVector3Array, normals: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, outward: Vector3
) -> void:
	var normal := (c - a).cross(b - a)
	# Skip collapsed triangles: CSG needs a closed surface without zero-area faces.
	if normal.is_zero_approx():
		return
	if normal.dot(outward) < 0.0:
		var swap := b
		b = c
		c = swap
		normal = -normal
	vertices.append_array([a, b, c])
	for i in 3:
		normals.append(normal.normalized())


static func _signed_area(points: PackedVector2Array) -> float:
	var twice := 0.0
	for i in points.size():
		twice += points[i].cross(points[(i + 1) % points.size()])
	return twice / 2.0
