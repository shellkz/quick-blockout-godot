extends RefCounted
## Helpers for meshes built from a 2D outline, such as ExtrudeMesh and SweepMesh.


## Adds a triangle facing outward, the side Godot draws, with a flat normal.
static func add_triangle(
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


## Returns a copy of points that goes counter-clockwise.
static func counter_clockwise(points: PackedVector2Array) -> PackedVector2Array:
	var result := points.duplicate()
	if signed_area(points) < 0.0:
		result.reverse()
	return result


## Returns the area of the outline, negative if it goes clockwise.
static func signed_area(points: PackedVector2Array) -> float:
	var twice := 0.0
	for i in points.size():
		twice += points[i].cross(points[(i + 1) % points.size()])
	return twice / 2.0


## Returns mesh arrays holding vertices and normals, with one index per vertex.
static func to_arrays(vertices: PackedVector3Array, normals: PackedVector3Array) -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(range(vertices.size()))
	return arrays
