extends SubViewport
## Root of scene/preview.tscn. Renders a mesh file into one PNG of four views: two views from
## above at 45 degrees, then a front view and a side view. All views are orthographic, over a grid
## on the ground (y = 0). Needs a display driver that renders, not headless.

const LINE_COLOR := Color(0.3, 0.3, 0.32)
## Label, yaw in degrees (0 looks from +z, 90 from +x), and pitch in degrees (looking down).
const VIEWS := [
	["from +x +z, 30 deg down", 45.0, 30.0],
	["from -x -z, 30 deg down", 225.0, 30.0],
	["front, from +z", 0.0, 0.0],
	["side, from +x", 90.0, 0.0],
]

@export var model: MeshInstance3D
@export var grid: MeshInstance3D
@export var camera: Camera3D
@export var label: Label

var error := ""


## Renders the mesh at mesh_path into png_path. Returns false on failure, with the reason in error.
## The scene must be in the scene tree.
func render(mesh_path: String, png_path: String) -> bool:
	var mesh := load(mesh_path) as Mesh
	if mesh == null:
		error = "cannot load %s" % mesh_path
		return false
	var aabb := mesh.get_aabb()
	var step := _grid_step(aabb)
	model.mesh = mesh
	grid.mesh = _grid_lines(aabb, step)

	var sheet := Image.create(size.x * 2, size.y * 2, false, Image.FORMAT_RGBA8)
	for i: int in VIEWS.size():
		label.text = "%s, grid %s m" % [VIEWS[i][0], step]
		_place_camera(aabb, VIEWS[i][1], VIEWS[i][2])
		# The first frame after a change may still show the old camera.
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image := get_texture().get_image()
		image.convert(Image.FORMAT_RGBA8)
		sheet.blit_rect(image, Rect2i(Vector2i.ZERO, size), Vector2i(i % 2, floori(i / 2.0)) * size)

	sheet.fill_rect(Rect2i(size.x - 1, 0, 2, size.y * 2), LINE_COLOR)
	sheet.fill_rect(Rect2i(0, size.y - 1, size.x * 2, 2), LINE_COLOR)
	var result := sheet.save_png(png_path)
	if result != OK:
		error = "cannot save %s, %s" % [png_path, error_string(result)]
		return false
	return true


## Returns a grid spacing of a power of ten that fits a few cells across the model.
func _grid_step(aabb: AABB) -> float:
	var longest := maxf(aabb.get_longest_axis_size(), 0.001)
	return pow(10.0, floorf(log(longest / 2.0) / log(10.0)))


## Returns grid lines on the ground (y = 0), step apart, covering the model and some margin.
func _grid_lines(aabb: AABB, step: float) -> ImmediateMesh:
	var low := Vector2(floorf(aabb.position.x / step) - 2, floorf(aabb.position.z / step) - 2) * step
	var high := Vector2(ceilf(aabb.end.x / step) + 2, ceilf(aabb.end.z / step) + 2) * step
	var lines := ImmediateMesh.new()
	lines.surface_begin(Mesh.PRIMITIVE_LINES)
	var x := low.x
	while x <= high.x + step * 0.5:
		lines.surface_add_vertex(Vector3(x, 0, low.y))
		lines.surface_add_vertex(Vector3(x, 0, high.y))
		x += step
	var z := low.y
	while z <= high.y + step * 0.5:
		lines.surface_add_vertex(Vector3(low.x, 0, z))
		lines.surface_add_vertex(Vector3(high.x, 0, z))
		z += step
	lines.surface_end()
	return lines


## Points the camera at the model from yaw and pitch, and sizes it to fit the whole model.
func _place_camera(aabb: AABB, yaw: float, pitch: float) -> void:
	var center := aabb.get_center()
	var radius := maxf(aabb.size.length() / 2.0, 0.001)
	var direction := Vector3(sin(deg_to_rad(yaw)) * cos(deg_to_rad(pitch)), sin(deg_to_rad(pitch)),
			cos(deg_to_rad(yaw)) * cos(deg_to_rad(pitch)))
	var view := Transform3D(Basis(), center + direction * radius * 4.0).looking_at(center, Vector3.UP)

	# Center the view on the model's corners as the camera sees them.
	var inverse := view.affine_inverse()
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	for i: int in 8:
		var corner := inverse * aabb.get_endpoint(i)
		low = low.min(Vector2(corner.x, corner.y))
		high = high.max(Vector2(corner.x, corner.y))
	var middle := (low + high) / 2.0
	view.origin += view.basis.x * middle.x + view.basis.y * middle.y

	camera.transform = view
	camera.size = maxf(high.x - low.x, high.y - low.y) * 1.2
	camera.near = radius * 0.01
	camera.far = radius * 10.0
