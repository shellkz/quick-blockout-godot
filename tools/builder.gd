extends RefCounted
## Converts a JSON model into a CSG node tree, and saves it as a scene or a baked mesh.
## On failure, error holds the location and the reason.

const Frustum = preload("res://scripts/csg/frustum_mesh.gd")
const Mirror = preload("res://scripts/csg/csg_mirror_3d.gd")
const Paint = preload("res://scripts/csg/csg_paint_3d.gd")

const COMMON_FIELDS: Array[String] = ["type", "name", "position", "rotation"]
const AXES: Array[String] = ["x", "y", "z"]
const DEFAULT_SEGMENTS := 12
## Smallest radial_segments that CylinderMesh and SphereMesh accept.
const MIN_SEGMENTS := 4
const DEFAULT_COLOR := Color("#d9ccb8")

var error := ""

var _materials := {}
var _default_material := _new_material("default", DEFAULT_COLOR)

## Definition of each node type.
## validate(data, location) -> bool: checks the fields.
## build(data, location) -> CSGShape3D: creates the node, without the common fields.
var _nodes := {
	"box": {
		"validate": _check_shape.bind(["size"], ["material"], []),
		"build": _build_box,
	},
	"cylinder": {
		"validate": _check_cylinder,
		"build": _build_cylinder,
	},
	"sphere": {
		"validate": _check_fields.bind(["radius"], ["segments", "rings", "material"]),
		"build": _build_sphere,
	},
	"frustum": {
		"validate": _check_shape.bind(["bottom", "top"], ["topOffset", "material"], ["height"]),
		"build": _build_frustum,
	},
	"group": {
		"validate": _check_fields.bind(["nodes"], []),
		"build": _build_combiner.bind(CSGShape3D.OPERATION_UNION),
	},
	"subtract": {
		"validate": _check_fields.bind(["nodes"], []),
		"build": _build_combiner.bind(CSGShape3D.OPERATION_SUBTRACTION),
	},
	"mirror": {
		"validate": _check_fields.bind(["axes", "nodes"], []),
		"build": _build_mirror,
	},
	"paint": {
		"validate": _check_fields.bind(["body", "region", "material"], []),
		"build": _build_paint,
	},
}


## Reads a JSON file and returns its CSG node tree, or null on failure. The caller frees the tree.
func build_csg(json_path: String) -> CSGShape3D:
	error = ""
	var file := FileAccess.open(json_path, FileAccess.READ)
	if file == null:
		_fail(json_path, "無法讀取，%s" % error_string(FileAccess.get_open_error()))
		return null

	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK:
		_fail(json_path, "JSON 第 %d 行有錯，%s" % [json.get_error_line(), json.get_error_message()])
		return null
	if json.data is not Dictionary or not json.data.has("solid"):
		_fail(json_path, "最外層必須是物件，而且要有 solid")
		return null
	for key: String in json.data:
		if key not in ["materials", "solid"]:
			_fail(key, "不認得的欄位")
			return null
	if not _build_materials(json.data.get("materials", {})):
		return null
	return _build_node(json.data["solid"], "solid")


## Fills _materials with one material per name in the JSON materials list.
func _build_materials(value: Variant) -> bool:
	_materials = {}
	if value is not Dictionary:
		_fail("materials", "必須是物件")
		return false
	for material_name: String in value:
		var location := "materials.%s" % material_name
		var definition: Variant = value[material_name]
		if definition is not Dictionary:
			_fail(location, "必須是物件")
			return false
		for key: String in definition:
			if key != "color":
				_fail("%s.%s" % [location, key], "不認得的欄位")
				return false
		if not definition.has("color"):
			_fail(location + ".color", "缺少必填欄位")
			return false
		var color: Variant = definition["color"]
		if color is not String or color.length() != 7 or not color.begins_with("#") or not Color.html_is_valid(color):
			_fail(location + ".color", "必須是 \"#rrggbb\"")
			return false
		_materials[material_name] = _new_material(material_name, Color.html(color))
	return true


func _new_material(material_name: String, color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.resource_name = material_name
	material.albedo_color = color
	material.uv1_triplanar = true
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	return material


## Saves scene_root and its descendants as a scene.
func save_scene(scene_root: Node, path: String) -> bool:
	error = ""
	_set_owner(scene_root, scene_root)
	var scene := PackedScene.new()
	var result := scene.pack(scene_root)
	if result != OK:
		_fail(path, "無法打包場景，%s" % error_string(result))
		return false
	return _save(scene, path)


## Computes the CSG tree and returns it as a mesh, or null on failure.
## Each surface is named after its material. The surfaces follow the order of the JSON materials
## list, and the default material comes last.
func bake_mesh(scene_tree: SceneTree, csg_root: CSGShape3D) -> ArrayMesh:
	error = ""
	# Wrap the tree in an identity combiner: baking drops the transform of the topmost node.
	# Then wait a frame, because CSG shapes update deferred and only inside the scene tree.
	var wrapper := CSGCombiner3D.new()
	wrapper.add_child(csg_root)
	scene_tree.root.add_child(wrapper)
	await scene_tree.process_frame
	var mesh := wrapper.bake_static_mesh()
	wrapper.remove_child(csg_root)
	wrapper.free()
	if mesh == null or mesh.get_surface_count() == 0:
		_fail("solid", "算出來的形狀是空的")
		return null
	return _sort_surfaces(mesh)


func _sort_surfaces(mesh: ArrayMesh) -> ArrayMesh:
	var surfaces := {}
	for surface in mesh.get_surface_count():
		surfaces[mesh.surface_get_material(surface)] = surface
	var sorted := ArrayMesh.new()
	for material: Material in _materials.values() + [_default_material]:
		if not surfaces.has(material):
			continue
		sorted.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(surfaces[material]))
		var last := sorted.get_surface_count() - 1
		sorted.surface_set_material(last, material)
		sorted.surface_set_name(last, material.resource_name)
	return sorted


## Saves a resource, such as a baked mesh.
func save_resource(resource: Resource, path: String) -> bool:
	error = ""
	return _save(resource, path)


## Returns a MeshInstance3D named model_name that refers to the mesh file mesh_file.
## mesh_file is a file name without a folder, relative to the scene that the node is saved in.
func build_scene(model_name: String, mesh_file: String) -> MeshInstance3D:
	# The placeholder has no data. A saved scene only records its path, and loads the real mesh from it.
	var placeholder := ArrayMesh.new()
	placeholder.take_over_path(mesh_file)
	var instance := MeshInstance3D.new()
	instance.name = model_name
	instance.mesh = placeholder
	return instance


func _save(resource: Resource, path: String) -> bool:
	var result := ResourceSaver.save(resource, path)
	if result != OK:
		_fail(path, "無法存檔，%s" % error_string(result))
	return result == OK


## Builds the node described by data, including its children. Returns null on failure.
## location is the position of data in the JSON, such as solid.nodes[1].
func _build_node(data: Variant, location: String) -> CSGShape3D:
	if data is not Dictionary:
		_fail(location, "必須是物件")
		return null
	if not data.has("type"):
		_fail(location + ".type", "缺少必填欄位")
		return null
	if not _nodes.has(data["type"]):
		_fail(location + ".type", "不認得的 type：%s" % [data["type"]])
		return null

	var factory: Dictionary = _nodes[data["type"]]
	if not factory.validate.call(data, location):
		return null
	var node: CSGShape3D = factory.build.call(data, location)
	_apply_common(node, data, location)

	if error != "":
		node.free()
		return null
	return node


func _build_box(data: Dictionary, location: String) -> CSGShape3D:
	var mesh := BoxMesh.new()
	if data.has("from"):
		var section := _to_vector2(data["size"], location + ".size")
		mesh.size = Vector3(section.x, _to_length(data, location), section.y)
	else:
		mesh.size = _to_vector3(data["size"], location + ".size")
	if minf(mesh.size.x, minf(mesh.size.y, mesh.size.z)) <= 0.0:
		_fail(location + ".size", "必須大於 0")
	return _mesh_node(mesh, data, location)


## Builds a cylinder, a cone or a prism, depending on the radii and segments.
func _build_cylinder(data: Dictionary, location: String) -> CSGShape3D:
	var mesh := CylinderMesh.new()
	if data.has("radius"):
		mesh.bottom_radius = _to_positive(data["radius"], location + ".radius")
		mesh.top_radius = mesh.bottom_radius
	else:
		mesh.bottom_radius = _to_non_negative(data["bottomRadius"], location + ".bottomRadius")
		mesh.top_radius = _to_non_negative(data["topRadius"], location + ".topRadius")
		if mesh.bottom_radius == 0.0 and mesh.top_radius == 0.0:
			_fail(location + ".topRadius", "不能和 bottomRadius 都是 0")
	mesh.height = _to_length(data, location)
	if _is_number(data.get("segments")) and data["segments"] == 3:
		_fail(location + ".segments", "至少是 4，三角柱請用 frustum，把 top 的其中一邊設成 0")
	mesh.radial_segments = _to_count(data.get("segments", DEFAULT_SEGMENTS), MIN_SEGMENTS, location + ".segments")
	return _mesh_node(mesh, data, location)


func _build_sphere(data: Dictionary, location: String) -> CSGShape3D:
	var mesh := SphereMesh.new()
	mesh.radius = _to_positive(data["radius"], location + ".radius")
	mesh.height = mesh.radius * 2.0
	mesh.radial_segments = _to_count(data.get("segments", DEFAULT_SEGMENTS), MIN_SEGMENTS, location + ".segments")
	var rings := _to_count(data.get("rings", maxi(int(mesh.radial_segments / 2.0), 2)), 2, location + ".rings")
	# JSON counts the bands from pole to pole, Godot counts the edge loops between them.
	mesh.rings = rings - 1
	return _mesh_node(mesh, data, location)


func _build_frustum(data: Dictionary, location: String) -> CSGShape3D:
	var mesh := Frustum.new()
	mesh.bottom = _to_vector2(data["bottom"], location + ".bottom")
	if minf(mesh.bottom.x, mesh.bottom.y) <= 0.0:
		_fail(location + ".bottom", "必須大於 0")
	mesh.top = _to_vector2(data["top"], location + ".top")
	if minf(mesh.top.x, mesh.top.y) < 0.0:
		_fail(location + ".top", "不能小於 0")
	mesh.height = _to_length(data, location)
	mesh.top_offset = _to_vector2(data.get("topOffset", [0, 0]), location + ".topOffset")
	return _mesh_node(mesh, data, location)


func _mesh_node(mesh: Mesh, data: Dictionary, location: String) -> CSGMesh3D:
	var node := CSGMesh3D.new()
	node.mesh = mesh
	node.material = _to_material(data["material"], location + ".material") if data.has("material") else _default_material
	return node


## Builds a combiner that applies operation to every child after the first.
func _build_combiner(data: Dictionary, location: String, operation: CSGShape3D.Operation) -> CSGShape3D:
	var combiner := CSGCombiner3D.new()
	_add_nodes(combiner, data["nodes"], location + ".nodes", operation)
	return combiner


func _add_nodes(parent: CSGShape3D, nodes: Variant, location: String, operation: CSGShape3D.Operation) -> void:
	if nodes is not Array or nodes.is_empty():
		_fail(location, "必須是陣列，而且不能是空的")
		return
	for i: int in nodes.size():
		var child := _build_node(nodes[i], "%s[%d]" % [location, i])
		if child == null:
			return
		if i > 0:
			child.operation = operation
		parent.add_child(child, true)


## Builds a CSGMirror3D that holds the union of nodes.
func _build_mirror(data: Dictionary, location: String) -> CSGShape3D:
	var mirror := Mirror.new()
	mirror.axes = _to_axis_flags(data["axes"], location + ".axes")
	_add_nodes(mirror, data["nodes"], location + ".nodes", CSGShape3D.OPERATION_UNION)
	return mirror


## Builds a CSGPaint3D that changes the material of body inside region.
func _build_paint(data: Dictionary, location: String) -> CSGShape3D:
	var paint := Paint.new()
	paint.material = _to_material(data["material"], location + ".material")
	for key: String in ["body", "region"]:
		var shape := _build_node(data[key], "%s.%s" % [location, key])
		if shape == null:
			return paint
		paint.add_child(shape, true)
		if key == "region":
			shape.operation = CSGShape3D.OPERATION_SUBTRACTION
			# Rounding can leave tiny faces of the region on the surface, so hide them in the paint.
			_set_material(shape, paint.material)
	return paint


## Sets the material of node and all its descendants.
func _set_material(node: Node, material: Material) -> void:
	if "material" in node:
		node.set("material", material)
	for child in node.get_children():
		_set_material(child, material)


## Converts axis names to CSGMirror3D.axes flags, such as ["x", "z"] to 5.
func _to_axis_flags(value: Variant, location: String) -> int:
	var flags := 0
	if value is Array:
		for axis: Variant in value:
			var flag := 1 << AXES.find(axis) if axis in AXES else 0
			if flag == 0 or flags & flag:
				flags = 0
				break
			flags |= flag
	if flags == 0:
		_fail(location, "必須是 \"x\"、\"y\"、\"z\" 組成的陣列，不能是空的或重複")
	return flags


func _apply_common(node: Node3D, data: Dictionary, location: String) -> void:
	var node_name: Variant = data.get("name", data["type"])
	if node_name is String and node_name != "":
		node.name = node_name
	else:
		_fail(location + ".name", "必須是文字，而且不能是空的")
	if data.has("position"):
		node.position = _to_vector3(data["position"], location + ".position")
	if data.has("rotation"):
		node.rotation_degrees = _to_vector3(data["rotation"], location + ".rotation")
	if data.has("from"):
		node.transform = _between(_to_vector3(data["from"], location + ".from"), _to_vector3(data["to"], location + ".to"))


## Returns the height of a shape, or the distance between its end points if it has them.
func _to_length(data: Dictionary, location: String) -> float:
	if not data.has("from"):
		return _to_positive(data["height"], location + ".height")
	var from := _to_vector3(data["from"], location + ".from")
	var to := _to_vector3(data["to"], location + ".to")
	if from.is_equal_approx(to):
		_fail(location + ".to", "不能和 from 是同一點")
	return from.distance_to(to)


## Returns the transform that puts the bottom of a centered shape at from and its top at to.
func _between(from: Vector3, to: Vector3) -> Transform3D:
	var direction := from.direction_to(to)
	# Keep the width (x) level, so that a leaning board lies flat against a wall.
	# A vertical shape has no level direction of its own, so it keeps the x axis.
	var side := Vector3.UP.cross(direction).normalized()
	if side.is_zero_approx():
		side = Vector3.RIGHT
	return Transform3D(Basis(side, direction, side.cross(direction)), (from + to) / 2.0)


## Checks the fields of a shape that can be placed by its two end points.
## from and to replace position, rotation, topOffset and the fields in lengths.
func _check_shape(data: Dictionary, location: String, required: Array, optional: Array, lengths: Array) -> bool:
	if not data.has("from") and not data.has("to"):
		return _check_fields(data, location, required + lengths, optional)
	for key: String in ["position", "rotation", "topOffset"] + lengths:
		if data.has(key):
			_fail("%s.%s" % [location, key], "不能和 from、to 一起寫")
			return false
	return _check_fields(data, location, required + ["from", "to"], optional)


## Checks the fields of a cylinder, which needs either radius or both bottomRadius and topRadius.
func _check_cylinder(data: Dictionary, location: String) -> bool:
	var has_radii := data.has("bottomRadius") or data.has("topRadius")
	if has_radii and data.has("radius"):
		_fail(location + ".radius", "不能和 bottomRadius、topRadius 一起寫")
		return false
	var radii := ["bottomRadius", "topRadius"] if has_radii else ["radius"]
	return _check_shape(data, location, radii, ["segments", "material"], ["height"])


## Checks that data has every required field and no unknown ones.
func _check_fields(data: Dictionary, location: String, required: Array, optional: Array) -> bool:
	for key: String in data:
		if key not in COMMON_FIELDS and key not in required and key not in optional:
			_fail("%s.%s" % [location, key], "不認得的欄位")
			return false
	for key: String in required:
		if not data.has(key):
			_fail("%s.%s" % [location, key], "缺少必填欄位")
			return false
	return true


## Returns the material with the given name from the JSON materials list.
func _to_material(value: Variant, location: String) -> Material:
	if _materials.has(value):
		return _materials[value]
	_fail(location, "materials 裡沒有這個名字：%s" % [value])
	return null


func _to_vector2(value: Variant, location: String) -> Vector2:
	if value is Array and value.size() == 2 and value.all(_is_number):
		return Vector2(value[0], value[1])
	_fail(location, "必須是兩個數字")
	return Vector2.ZERO


func _to_vector3(value: Variant, location: String) -> Vector3:
	if value is Array and value.size() == 3 and value.all(_is_number):
		return Vector3(value[0], value[1], value[2])
	_fail(location, "必須是三個數字")
	return Vector3.ZERO


func _to_positive(value: Variant, location: String) -> float:
	if _is_number(value) and value > 0:
		return value
	_fail(location, "必須是大於 0 的數字")
	return 0.0


func _to_non_negative(value: Variant, location: String) -> float:
	if _is_number(value) and value >= 0:
		return value
	_fail(location, "必須是數字，而且不能小於 0")
	return 0.0


func _to_count(value: Variant, minimum: int, location: String) -> int:
	if _is_number(value) and value >= minimum and value == floorf(value):
		return int(value)
	_fail(location, "必須是整數，而且至少是 %d" % minimum)
	return minimum


func _is_number(value: Variant) -> bool:
	return value is float or value is int


## Sets the owner of every descendant of node to scene_root.
func _set_owner(node: Node, scene_root: Node) -> void:
	for child in node.get_children():
		child.owner = scene_root
		_set_owner(child, scene_root)


## Records an error, unless one is already recorded.
func _fail(location: String, message: String) -> void:
	if error == "":
		error = "%s：%s" % [location, message]
