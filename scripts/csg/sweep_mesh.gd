@tool
class_name SweepMesh
extends PrimitiveMesh
## Outline swept along a path of points, with mitered corners.
##
## The outline's [0, 0] is on the path. Its y axis starts as close to up as possible and its x axis
## is on the right when walking along the path; both turn with the path without twisting.

const Util = preload("res://scripts/csg/polygon_mesh_util.gd")

## Outline of the cross-section, in order around it. It must not cross itself.
@export var polygon := PackedVector2Array([Vector2(-0.05, -0.05), Vector2(0.05, -0.05), Vector2(0.05, 0.05), Vector2(-0.05, 0.05)]):
	set(value):
		polygon = value
		request_update()
## Points of the path, at least 2, without repeated neighbors.
@export var path := PackedVector3Array([Vector3(0, 0, 0), Vector3(0, 1, 0), Vector3(1, 1, 0)]):
	set(value):
		path = value
		request_update()
## Joins the last point back to the first, without end caps.
@export var closed := false:
	set(value):
		closed = value
		request_update()
## Radius of the arc that replaces each corner; smaller where the segments are too short.
@export var corner_radius := 0.0:
	set(value):
		corner_radius = value
		request_update()
## Number of edges on each rounded corner.
@export_range(1, 32) var corner_segments := 4:
	set(value):
		corner_segments = value
		request_update()
## Direction the outline's y axis starts closest to.
@export var up := Vector3.UP:
	set(value):
		up = value
		request_update()


func _create_mesh_array() -> Array:
	var profile := Util.counter_clockwise(polygon)
	var points := _rounded_path()
	var count := points.size()
	var segment_count := count if closed else count - 1

	var directions: Array[Vector3] = []
	var ups: Array[Vector3] = []
	var sides: Array[Vector3] = []
	for i in segment_count:
		directions.append(points[i].direction_to(points[(i + 1) % count]))
	var y := _start_up(directions[0])
	for i in segment_count:
		if i > 0:
			y = _transport(y, directions[i - 1], directions[i])
		ups.append(y)
		sides.append(directions[i].cross(y))

	var rings: Array[PackedVector3Array] = []
	for k in count:
		var incoming := posmod(k - 1, segment_count) if closed else maxi(k - 1, 0)
		var plane_normal := directions[incoming]
		if closed or (k > 0 and k < count - 1):
			plane_normal = (directions[incoming] + directions[k]).normalized()
		rings.append(_ring(profile, points[k], sides[incoming], ups[incoming], directions[incoming], plane_normal))

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	for i in segment_count:
		var a := rings[i]
		var b := rings[(i + 1) % count]
		for j in profile.size():
			var next := (j + 1) % profile.size()
			var p := profile[j]
			var q := profile[next]
			# The outline goes counter-clockwise, so the outside of each edge is on its right.
			var outward := sides[i] * (q.y - p.y) + ups[i] * (p.x - q.x)
			Util.add_triangle(vertices, normals, a[j], a[next], b[next], outward)
			Util.add_triangle(vertices, normals, a[j], b[next], b[j], outward)

	if not closed:
		var triangles := Geometry2D.triangulate_polygon(profile)
		for i in range(0, triangles.size(), 3):
			var first := rings[0]
			var last := rings[count - 1]
			var t := [triangles[i], triangles[i + 1], triangles[i + 2]]
			Util.add_triangle(vertices, normals, first[t[0]], first[t[1]], first[t[2]], -directions[0])
			Util.add_triangle(vertices, normals, last[t[0]], last[t[1]], last[t[2]], directions[-1])

	return Util.to_arrays(vertices, normals)


## Returns the outline placed at point by side and up_axis, pushed along direction onto the plane
## through point with plane_normal.
func _ring(
	profile: PackedVector2Array, point: Vector3, side: Vector3, up_axis: Vector3, direction: Vector3, plane_normal: Vector3
) -> PackedVector3Array:
	var ring := PackedVector3Array()
	for p in profile:
		var offset := side * p.x + up_axis * p.y
		offset -= direction * (offset.dot(plane_normal) / direction.dot(plane_normal))
		ring.append(point + offset)
	return ring


## Returns the direction nearest to up that is square to direction.
func _start_up(direction: Vector3) -> Vector3:
	var reference := up
	if absf(reference.normalized().dot(direction)) > 0.999:
		reference = Vector3.UP if reference.normalized().is_equal_approx(Vector3.BACK) else Vector3.BACK
	return (reference - direction * reference.dot(direction)).normalized()


## Returns y turned by the smallest rotation that takes from to to.
func _transport(y: Vector3, from: Vector3, to: Vector3) -> Vector3:
	var axis := from.cross(to)
	if axis.length() > 1e-6:
		y = y.rotated(axis.normalized(), from.angle_to(to))
	return (y - to * y.dot(to)).normalized()


## Returns the path with each corner replaced by an arc when corner_radius is more than 0.
func _rounded_path() -> PackedVector3Array:
	if corner_radius <= 0.0:
		return path
	var count := path.size()
	var result := PackedVector3Array()
	for k in count:
		if not closed and (k == 0 or k == count - 1):
			_append_unique(result, path[k])
		else:
			_append_arc(result, path[posmod(k - 1, count)], path[k], path[(k + 1) % count])
	if closed and result.size() > 1 and result[0].is_equal_approx(result[-1]):
		result.remove_at(result.size() - 1)
	return result


## Appends the arc that rounds the corner at point, between previous and next.
func _append_arc(result: PackedVector3Array, previous: Vector3, point: Vector3, next: Vector3) -> void:
	var incoming := previous.direction_to(point)
	var outgoing := point.direction_to(next)
	var angle := incoming.angle_to(outgoing)
	if angle < 0.001:
		_append_unique(result, point)
		return
	# Each arc may use at most half of each neighboring segment.
	var tangent := minf(corner_radius * tan(angle / 2.0), minf(previous.distance_to(point), point.distance_to(next)) / 2.0)
	var radius := tangent / tan(angle / 2.0)
	var start := point - incoming * tangent
	var inward := (outgoing - incoming * incoming.dot(outgoing)).normalized()
	var center := start + inward * radius
	var axis := incoming.cross(outgoing).normalized()
	for i in corner_segments + 1:
		_append_unique(result, center + (start - center).rotated(axis, angle * i / corner_segments))


func _append_unique(points: PackedVector3Array, point: Vector3) -> void:
	if points.is_empty() or not point.is_equal_approx(points[-1]):
		points.append(point)
