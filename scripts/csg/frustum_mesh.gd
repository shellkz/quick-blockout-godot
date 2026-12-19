@tool
class_name FrustumMesh
extends PrimitiveMesh
## Box whose top and bottom can differ in size.
##
## Centered vertically at half its height, and horizontally at the center of the bottom.

## Width (x) and depth (z) of the bottom.
@export var bottom := Vector2(1.0, 1.0):
	set(value):
		bottom = value
		request_update()
## Width (x) and depth (z) of the top. Zero in one axis makes a ridge, in both a pyramid.
@export var top := Vector2(0.5, 0.5):
	set(value):
		top = value
		request_update()
@export var height := 1.0:
	set(value):
		height = value
		request_update()
## Offset (x, z) of the center of the top.
@export var top_offset := Vector2.ZERO:
	set(value):
		top_offset = value
		request_update()


func _create_mesh_array() -> Array:
	var b := _corners(bottom, Vector2.ZERO, -height / 2.0)
	var t := _corners(top, top_offset, height / 2.0)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	_add_quad(vertices, normals, t[0], t[1], t[2], t[3])
	_add_quad(vertices, normals, b[3], b[2], b[1], b[0])
	for i in 4:
		var next := (i + 1) % 4
		_add_quad(vertices, normals, b[i], b[next], t[next], t[i])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(range(vertices.size()))
	return arrays


## Returns the corners of a horizontal rectangle, clockwise seen from above.
func _corners(size: Vector2, center: Vector2, y: float) -> Array[Vector3]:
	var half := size / 2.0
	return [
		Vector3(center.x - half.x, y, center.y - half.y),
		Vector3(center.x + half.x, y, center.y - half.y),
		Vector3(center.x + half.x, y, center.y + half.y),
		Vector3(center.x - half.x, y, center.y + half.y),
	]


## Adds a flat quad whose corners are given clockwise seen from outside.
func _add_quad(
	vertices: PackedVector3Array, normals: PackedVector3Array, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3
) -> void:
	for triangle: Array in [[p0, p1, p2], [p0, p2, p3]]:
		var normal: Vector3 = (triangle[2] - triangle[0]).cross(triangle[1] - triangle[0])
		# Skip collapsed triangles, which appear when the top is a ridge or a point:
		# CSG needs a closed surface without zero-area faces.
		if normal.is_zero_approx():
			continue
		for vertex: Vector3 in triangle:
			vertices.append(vertex)
			normals.append(normal.normalized())
