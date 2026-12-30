extends RefCounted
## Converts a JSON model into a tree of baked parts, and saves it as a mesh, a scene or a glTF file.
## On failure, error holds the location and the reason.

const Extrude = preload("res://scripts/csg/extrude_mesh.gd")
const Frustum = preload("res://scripts/csg/frustum_mesh.gd")
const Mirror = preload("res://scripts/csg/csg_mirror_3d.gd")
const Paint = preload("res://scripts/csg/csg_paint_3d.gd")
const Spin = preload("res://scripts/csg/spin_mesh.gd")
const Sweep = preload("res://scripts/csg/sweep_mesh.gd")

## Meta of a CSG root: its location in the JSON, for errors.
const LOCATION_META := &"location"
## Meta of a mirror Node3D: the axes to mirror its children across, as in CSGMirror3D.axes.
const MIRROR_META := &"mirror_axes"

const AXES: Array[String] = ["x", "y", "z"]
const DEFAULT_SEGMENTS := 12
## Smallest radial_segments that CylinderMesh and SphereMesh accept.
const MIN_SEGMENTS := 4
const DEFAULT_COLOR := Color("#d9ccb8")

## A field definition has:
## - type: a key of types.
## - required: true if the field must be written. Default false.
## - min: the smallest allowed number. above: the allowed numbers must be more than this.
## - max: the largest allowed number.
## - default: the default value for explain, a number or a text.
## - description: text for explain.

const TYPE_FIELD := {"type": "text", "required": true, "description": "Node type"}
const NAME_FIELD := {"type": "text", "default": "the type", "description": "Name of the Godot node; repeated names under one parent get a number"}
## Fields of every node.
const COMMON_FIELDS := {
	"type": TYPE_FIELD,
	"name": NAME_FIELD,
	"position": {"type": "vec3", "default": "[0, 0, 0]", "description": "Position of the center, relative to the parent's origin"},
	"rotation": {"type": "vec3", "default": "[0, 0, 0]", "description": "Angles in degrees, see ROTATION"},
}
## Fields of every node placed by from and to, instead of COMMON_FIELDS.
const SPAN_COMMON_FIELDS := {
	"type": TYPE_FIELD,
	"name": NAME_FIELD,
	"from": {"type": "vec3", "required": true, "description": "Center of the bottom end"},
	"to": {"type": "vec3", "required": true, "description": "Center of the top end, not the same point as from"},
}
## Fields of each entry in the materials of the file.
const MATERIAL_FIELDS := {
	"color": {"type": "color", "required": true, "description": "Color"},
}
const SHAPE_MATERIAL := {"type": "material", "description": "Material; without it, the default beige"}
const SEGMENTS := {"type": "count", "min": MIN_SEGMENTS, "default": DEFAULT_SEGMENTS, "description": "Number of sides around"}
const HEIGHT := {"type": "number", "required": true, "above": 0, "description": "Height along y"}
const RADIUS := {"type": "number", "above": 0, "description": "Radius"}
const BOTTOM_RADIUS := {"type": "number", "min": 0, "description": "Radius of the bottom (-y)"}
const TOP_RADIUS := {"type": "number", "min": 0, "description": "Radius of the top (+y)"}
const BOTTOM := {"type": "vec2", "required": true, "above": 0, "description": "[width, depth] of the bottom"}
const TOP := {"type": "vec2", "required": true, "min": 0, "description": "[width, depth] of the top"}

## Shapes that a polygon or path field can take instead of points, centered on [0, 0]. The key of the
## field that names the shape is the shape's name, such as {"circle": 0.1}.
const OUTLINE_SHAPES := {
	"circle": {
		"description": "A circle, or a regular polygon with few segments.",
		"fields": {
			"circle": {"type": "number", "required": true, "above": 0, "description": "Radius"},
			"segments": {"type": "count", "min": 3, "default": DEFAULT_SEGMENTS, "description": "Number of sides"},
		},
	},
	"rect": {
		"description": "A rectangle, with rounded corners if radius is more than 0.",
		"fields": {
			"rect": {"type": "vec2", "required": true, "above": 0, "description": "[width, height]"},
			"radius": {"type": "number", "min": 0, "default": 0, "description": "Corner radius, at most half the shorter side"},
			"segments": {"type": "count", "min": 1, "default": 4, "description": "Number of edges on each rounded corner"},
		},
	},
}

var error := ""

## Value types of fields.
## check(value, field) -> String: returns the reason value is invalid, or "" if it is valid.
var types := {
	"number": {"description": "a number", "check": _check_number},
	"count": {"description": "a whole number", "check": _check_count},
	"bool": {"description": "true or false", "check": _check_bool},
	"vec2": {"description": "an array of 2 numbers", "check": _check_vector.bind(2)},
	"vec3": {"description": "an array of 3 numbers [x, y, z]", "check": _check_vector.bind(3)},
	"text": {"description": "a non-empty string", "check": _check_text},
	"color": {"description": "\"#rrggbb\"", "check": _check_color},
	"material": {"description": "a name in materials", "check": _check_material},
	"axes": {"description": "an array of \"x\", \"y\", \"z\", not empty, no repeats", "check": _check_axes},
	"polygon": {"description": "an array of at least 3 points [x, y], in order around the outline, not crossing itself; or a shape from OUTLINE SHAPES", "check": _check_polygon},
	"path": {"description": "an array of at least 2 points [x, y, z], neighbors not the same, not turning straight back; or a shape from OUTLINE SHAPES, in the xy plane and closed", "check": _check_path},
	"node": {"description": "a node", "check": _check_object},
	"nodes": {"description": "a non-empty array of nodes", "check": _check_nodes},
}

## Definition of each node type:
## - description: text for explain.
## - fields: the fields of this type, besides COMMON_FIELDS.
## - span_fields: the fields of this type when from and to place it, besides SPAN_COMMON_FIELDS.
##   Without it, from and to cannot place this type.
## - check(data, location) -> bool: checks rules between fields. Optional.
## - build(data, location) -> CSGShape3D: creates the node, without the common fields.
var nodes := {
	"box": {
		"description": "A box, centered on its origin.",
		"fields": {
			"size": {"type": "vec3", "required": true, "above": 0, "description": "Lengths along x, y, z"},
			"material": SHAPE_MATERIAL,
		},
		"span_fields": {
			"size": {"type": "vec2", "required": true, "above": 0, "description": "[width, thickness]; from and to give the length"},
			"material": SHAPE_MATERIAL,
		},
		"build": _build_box,
	},
	"cylinder": {
		"description": "A cylinder standing along y, centered on its origin. Give either radius, or both bottomRadius and topRadius: different radii make a tapered cylinder, a radius of 0 makes a cone. Few segments make a prism (6 = hexagonal); for a triangular prism, use frustum.",
		"fields": {
			"radius": RADIUS,
			"bottomRadius": BOTTOM_RADIUS,
			"topRadius": TOP_RADIUS,
			"height": HEIGHT,
			"segments": SEGMENTS,
			"material": SHAPE_MATERIAL,
		},
		"span_fields": {
			"radius": RADIUS,
			"bottomRadius": BOTTOM_RADIUS,
			"topRadius": TOP_RADIUS,
			"segments": SEGMENTS,
			"material": SHAPE_MATERIAL,
		},
		"check": _check_cylinder,
		"build": _build_cylinder,
	},
	"sphere": {
		"description": "A sphere, centered on its origin. Its bottom is a point: on the ground, its center y is radius.",
		"fields": {
			"radius": {"type": "number", "required": true, "above": 0, "description": "Radius"},
			"segments": SEGMENTS,
			"rings": {"type": "count", "min": 2, "default": "half of segments", "description": "Number of bands from pole to pole"},
			"material": SHAPE_MATERIAL,
		},
		"build": _build_sphere,
	},
	"frustum": {
		"description": "A box whose top can differ in size, centered on its origin. Widths along x, depths along z. top [w, 0] makes a gable roof, [0, 0] a pyramid.",
		"fields": {
			"bottom": BOTTOM,
			"top": TOP,
			"height": HEIGHT,
			"topOffset": {"type": "vec2", "default": "[0, 0]", "description": "[x, z] shift of the top's center, for ramps and single-slope roofs"},
			"material": SHAPE_MATERIAL,
		},
		"span_fields": {
			"bottom": BOTTOM,
			"top": TOP,
			"material": SHAPE_MATERIAL,
		},
		"build": _build_frustum,
	},
	"extrude": {
		"description": "A flat outline in the xy plane, made thick along z. Points are used as written: [0, 0] is the node's origin, and only the thickness is centered (z from -depth/2 to depth/2). A shape from OUTLINE SHAPES is centered on [0, 0]. The outline may be concave. For door and window holes with odd shapes, signs, L-shaped seats, stair sides, eaves.",
		"fields": {
			"polygon": {"type": "polygon", "required": true, "description": "The outline: [x, y] points in order around it, or a shape from OUTLINE SHAPES"},
			"depth": {"type": "number", "required": true, "above": 0, "description": "Thickness along z"},
			"material": SHAPE_MATERIAL,
		},
		"build": _build_extrude,
	},
	"sweep": {
		"description": "A cross-section (polygon) swept along a path; corners are mitered, so a square section keeps its thickness. The section's [0, 0] is on the path: center it for a path through the middle, or draw it from x = 0 to keep it on one side. Section y starts pointing up (+y; +z if the path starts vertical) and x is on the right when walking along the path; both turn with the path. A path shape lies in the xy plane around the origin, goes counter-clockwise and is closed; section x points outward and y along +z, so a frame around a window hole uses the hole's size as the path and a section from x = 0. For pipes, handrails, rails, window and door frames, rims, gaskets.",
		"fields": {
			"polygon": {"type": "polygon", "required": true, "description": "The cross-section: [x, y] points in order around it, or a shape from OUTLINE SHAPES"},
			"path": {"type": "path", "required": true, "description": "The points to sweep along, or a shape from OUTLINE SHAPES"},
			"closed": {"type": "bool", "default": "false", "description": "Joins the last point back to the first; only for a path of points"},
			"cornerRadius": {"type": "number", "min": 0, "default": 0, "description": "Rounds each corner of a path of points; smaller where the segments are too short"},
			"cornerSegments": {"type": "count", "min": 1, "default": 4, "description": "Number of edges on each rounded corner"},
			"material": SHAPE_MATERIAL,
		},
		"check": _check_sweep,
		"build": _build_sweep,
	},
	"spin": {
		"description": "A cross-section (polygon) turned about the node's own y axis: x is the distance from the axis (0 or more), y is the height. Points on the axis close the shape there. For a solid bottle, trace half its outline from the bottom center out, up the outside and back to the axis at the top; for a hollow pot, draw the wall's thickness into the section. Turning starts at +x and goes counter-clockwise seen from above; less than 360 degrees closes the two ends with the section. Lay it down with rotation, as with cylinder. For bottles, pots, bowls, vases, lamp shades, wheels; for a ring, sweep a circle along a circle path.",
		"fields": {
			"polygon": {"type": "polygon", "required": true, "description": "The cross-section: [x, y] points with x >= 0, in order around it"},
			"degrees": {"type": "number", "above": 0, "max": 360, "default": 360, "description": "How far to turn"},
			"segments": {"type": "count", "min": 3, "default": DEFAULT_SEGMENTS, "description": "Number of sides for a full turn; a part turn uses its share"},
			"material": SHAPE_MATERIAL,
		},
		"check": _check_spin,
		"build": _build_spin,
	},
	"group": {
		"description": "Its children, moved and rotated as one piece. Child coordinates are relative to the group's origin. Inside subtract or paint, the children are joined into one shape; elsewhere they stay separate parts that may overlap.",
		"fields": {
			"nodes": {"type": "nodes", "required": true, "description": "Children"},
		},
		"build": _build_combiner.bind(CSGShape3D.OPERATION_UNION),
	},
	"subtract": {
		"description": "The first child minus all the others. If the body is made of several shapes, wrap them in a group first, or the second shape is cut away too. Cut faces take the cutter's material.",
		"fields": {
			"nodes": {"type": "nodes", "required": true, "description": "The body, then the shapes to cut away"},
		},
		"build": _build_combiner.bind(CSGShape3D.OPERATION_SUBTRACTION),
	},
	"mirror": {
		"description": "Its children plus a mirrored copy for each axis. \"x\" mirrors across the plane x = 0 (left and right); [\"x\", \"z\"] makes four copies. The plane goes through the origin of the space the mirror is in. Write one side only (for example x > 0), and keep parts that cross the plane outside the mirror.",
		"fields": {
			"axes": {"type": "axes", "required": true, "description": "Axes to mirror across"},
			"nodes": {"type": "nodes", "required": true, "description": "Children to mirror"},
		},
		"build": _build_mirror,
	},
	"array": {
		"description": "count copies of its children, each moved by step from the one before. The first copy stays at the array's origin, or with center the copies are centered on it. Each copy is a group; inside subtract or paint the copies are joined into one shape, so one array of cutters makes a row of holes. For rows of columns, posts, seats, lights, windows, and stairs (step up and forward).",
		"fields": {
			"count": {"type": "count", "min": 1, "required": true, "description": "Number of copies"},
			"step": {"type": "vec3", "required": true, "description": "[x, y, z] move from one copy to the next"},
			"center": {"type": "bool", "default": "false", "description": "Centers the row of copies on the array's origin"},
			"nodes": {"type": "nodes", "required": true, "description": "Children to copy"},
		},
		"build": _build_array,
	},
	"radial": {
		"description": "count copies of its children, turned about the node's own y axis. Put the children at the radius, such as a chair at [0.8, 0, 0]; each copy turns with its position, so chairs keep facing the center. Turning goes counter-clockwise seen from above. A full 360 degrees spaces the copies evenly (6 copies: every 60 degrees); less puts the first and last copies at the two ends of the angle. Each copy is a group, as in array. For chairs around a round table, spokes, clock marks, petals, legs of a round stool.",
		"fields": {
			"count": {"type": "count", "min": 1, "required": true, "description": "Number of copies"},
			"degrees": {"type": "number", "above": 0, "max": 360, "default": 360, "description": "The angle the copies spread over"},
			"nodes": {"type": "nodes", "required": true, "description": "Children to copy"},
		},
		"build": _build_array,
	},
	"paint": {
		"description": "Changes the part of body inside region to material; the shape stays the same. For windows, lights, stripes and tape. region should stick out a little past the surface of body; to paint several areas, make region a group.",
		"fields": {
			"body": {"type": "node", "required": true, "description": "The shape to paint"},
			"region": {"type": "node", "required": true, "description": "The area to paint; not added to the model, and its shapes need no material"},
			"material": {"type": "material", "required": true, "description": "The paint material"},
		},
		"build": _build_paint,
	},
}

var _materials := {}
var _default_material := _new_material("default", DEFAULT_COLOR)


## Reads a JSON file and returns its parts tree, or null on failure. The caller frees the tree.
## Outside subtract and paint, group and mirror become Node3D, and each other node becomes a
## MeshInstance3D with its own baked mesh. Mirrored copies have the reflection in their mesh, not
## in their transform.
func build_parts_tree(scene_tree: SceneTree, json_path: String) -> Node3D:
	error = ""
	var solid: Variant = _read_model(json_path)
	if solid == null:
		return null
	var tree := _build_part(solid, "solid")
	if tree == null:
		return null

	# CSG shapes update deferred and only inside the scene tree.
	scene_tree.root.add_child(tree)
	await scene_tree.process_frame
	var shapes: Array[CSGShape3D] = []
	_find_csg_roots(tree, shapes)
	var instances: Array[MeshInstance3D] = []
	for shape in shapes:
		var instance := _bake_part(shape)
		if instance == null:
			break
		instances.append(instance)
	scene_tree.root.remove_child(tree)
	if error != "":
		tree.free()
		for instance in instances:
			instance.free()
		return null

	for i in shapes.size():
		if shapes[i] == tree:
			tree = instances[i]
		else:
			_replace(shapes[i], instances[i])
		shapes[i].free()
	_add_mirrored_copies(tree)
	return tree


## Returns every surface of the parts tree as one mesh, with one surface per material.
## The surfaces follow the order of the JSON materials list, and the default material comes last.
func merge_parts_tree(tree: Node3D) -> ArrayMesh:
	var surfaces := {}
	_append_parts(tree, tree.transform, surfaces)
	var merged := ArrayMesh.new()
	for material: Material in _materials.values() + [_default_material]:
		if not surfaces.has(material):
			continue
		merged.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surfaces[material])
		var last := merged.get_surface_count() - 1
		merged.surface_set_material(last, material)
		merged.surface_set_name(last, material.resource_name)
	return merged


## Returns the solid of the JSON file at json_path after filling _materials, or null on failure.
func _read_model(json_path: String) -> Variant:
	var file := FileAccess.open(json_path, FileAccess.READ)
	if file == null:
		_fail(json_path, "cannot read, %s" % error_string(FileAccess.get_open_error()))
		return null

	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK:
		_fail(json_path, "invalid JSON at line %d, %s" % [json.get_error_line(), json.get_error_message()])
		return null
	if json.data is not Dictionary or not json.data.has("solid"):
		_fail(json_path, "the top level must be an object with solid")
		return null
	for key: String in json.data:
		if key not in ["materials", "solid"]:
			_fail(key, "unknown field")
			return null
	if not _build_materials(json.data.get("materials", {})):
		return null
	return json.data["solid"]


## Builds group, mirror, array and radial as Node3D with their children, and any other node as a
## CSG tree. The copies of an array or radial are Node3D children of its Node3D.
## Returns null on failure.
func _build_part(data: Variant, location: String) -> Node3D:
	if data is not Dictionary or data.get("type") not in ["group", "mirror", "array", "radial"]:
		var shape := _build_node(data, location)
		if shape != null:
			shape.set_meta(LOCATION_META, location)
		return shape

	if not _check_node(data, location, nodes[data["type"]]):
		return null
	var part := Node3D.new()
	if data["type"] == "mirror":
		var axes := 0
		for axis: String in data["axes"]:
			axes |= 1 << AXES.find(axis)
		part.set_meta(MIRROR_META, axes)
	var targets: Array[Node3D] = [part]
	if data["type"] in ["array", "radial"]:
		targets = _array_copies(data, false)
		for copy in targets:
			part.add_child(copy, true)
	for target in targets:
		if not _add_parts(target, data["nodes"], location + ".nodes"):
			part.free()
			return null
	_apply_common(part, data)
	return part


## Builds each of children as a part and adds it to parent. Returns false on failure.
func _add_parts(parent: Node3D, children: Array, location: String) -> bool:
	for i: int in children.size():
		var child := _build_part(children[i], "%s[%d]" % [location, i])
		if child == null:
			return false
		parent.add_child(child, true)
	return true


## Returns the copies of an array or radial: count new Node3D, or CSGCombiner3D if csg is true,
## named after the node and its copy number, moved by step or turned about y.
func _array_copies(data: Dictionary, csg: bool) -> Array[Node3D]:
	var count := int(data["count"])
	var radial: bool = data["type"] == "radial"
	var step := Vector3.ZERO if radial else _to_vector3(data["step"])
	var start := -step * (count - 1) / 2.0 if data.get("center", false) else Vector3.ZERO
	var degrees: float = data.get("degrees", 360)
	# A full turn would put the last copy on the first, so it divides by count instead.
	var angle := degrees / count if is_equal_approx(degrees, 360.0) else degrees / maxi(count - 1, 1)
	var copies: Array[Node3D] = []
	for i in count:
		var copy: Node3D = CSGCombiner3D.new() if csg else Node3D.new()
		copy.name = "%s_%d" % [data.get("name", data["type"]), i + 1]
		if radial:
			copy.rotation_degrees.y = angle * i
		else:
			copy.position = start + step * i
		copies.append(copy)
	return copies


## Appends to shapes every CSG shape in node and its descendants that is not inside another CSG shape.
func _find_csg_roots(node: Node, shapes: Array[CSGShape3D]) -> void:
	if node is CSGShape3D:
		shapes.append(node)
		return
	for child in node.get_children():
		_find_csg_roots(child, shapes)


## Returns a MeshInstance3D with the baked mesh of shape and the same name and transform, or null
## if the shape is empty.
func _bake_part(shape: CSGShape3D) -> MeshInstance3D:
	var mesh := shape.bake_static_mesh()
	if mesh == null or mesh.get_surface_count() == 0:
		_fail(shape.get_meta(LOCATION_META), "the resulting shape is empty")
		return null
	var instance := MeshInstance3D.new()
	instance.name = shape.name
	instance.transform = shape.transform
	instance.mesh = _sort_surfaces(mesh)
	return instance


## Puts instance in the place of node in the tree. node is removed but not freed.
func _replace(node: Node, instance: Node) -> void:
	var parent := node.get_parent()
	var index := node.get_index()
	var node_name := node.name
	parent.remove_child(node)
	parent.add_child(instance)
	parent.move_child(instance, index)
	instance.name = node_name


## Adds the mirrored copies of the children of every mirror in node and its descendants, and removes
## the mirror marks. Inner mirrors go first, so that outer mirrors copy their copies too.
func _add_mirrored_copies(node: Node) -> void:
	for child in node.get_children():
		_add_mirrored_copies(child)
	if not node.has_meta(MIRROR_META):
		return
	var originals := node.get_children()
	for reflection in Mirror._reflections(node.get_meta(MIRROR_META)):
		var suffix := ""
		for i in 3:
			if reflection.basis[i][i] < 0.0:
				suffix += AXES[i]
		for original in originals:
			var copy: Node3D = original.duplicate()
			_reflect(copy, reflection.basis)
			copy.name = "%s_mirror_%s" % [original.name, suffix]
			node.add_child(copy, true)
	node.remove_meta(MIRROR_META)


## Mirrors node and its descendants with reflection, a diagonal basis of 1 and -1, keeping every
## transform free of reflection: each transform T becomes R * T * R, and each mesh is reflected.
func _reflect(node: Node3D, reflection: Basis) -> void:
	var mirror := Transform3D(reflection, Vector3.ZERO)
	node.transform = mirror * node.transform * mirror
	if node is MeshInstance3D:
		node.mesh = _reflect_mesh(node.mesh, reflection)
	for child: Node3D in node.get_children():
		_reflect(child, reflection)


## Returns a copy of mesh mirrored by reflection, with the triangles facing outward.
func _reflect_mesh(mesh: ArrayMesh, reflection: Basis) -> ArrayMesh:
	var scale := Vector3(reflection.x.x, reflection.y.y, reflection.z.z)
	# Mirroring across two planes is a rotation, which keeps the facing.
	var flips := reflection.determinant() < 0.0
	var result := ArrayMesh.new()
	for surface in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i in vertices.size():
			vertices[i] *= scale
		arrays[Mesh.ARRAY_VERTEX] = vertices
		if arrays[Mesh.ARRAY_NORMAL] != null:
			var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
			for i in normals.size():
				normals[i] *= scale
			arrays[Mesh.ARRAY_NORMAL] = normals
		if arrays[Mesh.ARRAY_TANGENT] != null:
			# The binormal is cross(normal, tangent) * w, so w flips with the facing to stay mirrored.
			var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
			for i in range(0, tangents.size(), 4):
				for axis in 3:
					tangents[i + axis] *= scale[axis]
				if flips:
					tangents[i + 3] = -tangents[i + 3]
			arrays[Mesh.ARRAY_TANGENT] = tangents
		if flips:
			var indices := PackedInt32Array()
			if arrays[Mesh.ARRAY_INDEX] != null:
				indices = arrays[Mesh.ARRAY_INDEX]
			else:
				indices = PackedInt32Array(range(vertices.size()))
			for i in range(0, indices.size(), 3):
				var second := indices[i + 1]
				indices[i + 1] = indices[i + 2]
				indices[i + 2] = second
			arrays[Mesh.ARRAY_INDEX] = indices
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		result.surface_set_material(surface, mesh.surface_get_material(surface))
		result.surface_set_name(surface, mesh.surface_get_name(surface))
	return result


## Appends every surface of the MeshInstance3D nodes in node and its descendants to the surface
## arrays of its material in surfaces, moved by transform and the transforms below node.
## transform must not mirror.
func _append_parts(node: Node3D, transform: Transform3D, surfaces: Dictionary) -> void:
	if node is MeshInstance3D:
		for surface in node.mesh.get_surface_count():
			var material: Material = node.mesh.surface_get_material(surface)
			if not surfaces.has(material):
				surfaces[material] = _empty_arrays()
			_append_arrays(surfaces[material], node.mesh.surface_get_arrays(surface), transform)
	for child: Node3D in node.get_children():
		_append_parts(child, transform * child.transform, surfaces)


## Returns surface arrays with no triangles, with vertices, normals, tangents, UVs and indices.
func _empty_arrays() -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array()
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array()
	arrays[Mesh.ARRAY_TANGENT] = PackedFloat32Array()
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array()
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array()
	return arrays


## Appends the triangles of the surface arrays source to target, moved by transform.
## A source without normals, tangents or UVs gets zeros, and one without indices gets one per vertex.
func _append_arrays(target: Array, source: Array, transform: Transform3D) -> void:
	var vertices: PackedVector3Array = target[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = target[Mesh.ARRAY_NORMAL]
	var tangents: PackedFloat32Array = target[Mesh.ARRAY_TANGENT]
	var uvs: PackedVector2Array = target[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = target[Mesh.ARRAY_INDEX]
	var offset := vertices.size()
	var count: int = source[Mesh.ARRAY_VERTEX].size()
	for vertex: Vector3 in source[Mesh.ARRAY_VERTEX]:
		vertices.append(transform * vertex)
	if source[Mesh.ARRAY_NORMAL] != null:
		for normal: Vector3 in source[Mesh.ARRAY_NORMAL]:
			normals.append((transform.basis * normal).normalized())
	else:
		normals.resize(offset + count)
	if source[Mesh.ARRAY_TANGENT] != null:
		var source_tangents: PackedFloat32Array = source[Mesh.ARRAY_TANGENT]
		for i in range(0, source_tangents.size(), 4):
			var tangent := transform.basis * Vector3(source_tangents[i], source_tangents[i + 1], source_tangents[i + 2])
			tangents.append_array([tangent.x, tangent.y, tangent.z, source_tangents[i + 3]])
	else:
		tangents.resize((offset + count) * 4)
	if source[Mesh.ARRAY_TEX_UV] != null:
		uvs.append_array(source[Mesh.ARRAY_TEX_UV])
	else:
		uvs.resize(offset + count)
	if source[Mesh.ARRAY_INDEX] != null:
		for index: int in source[Mesh.ARRAY_INDEX]:
			indices.append(offset + index)
	else:
		for index in count:
			indices.append(offset + index)
	target[Mesh.ARRAY_VERTEX] = vertices
	target[Mesh.ARRAY_NORMAL] = normals
	target[Mesh.ARRAY_TANGENT] = tangents
	target[Mesh.ARRAY_TEX_UV] = uvs
	target[Mesh.ARRAY_INDEX] = indices


## Fills _materials with one material per name in the JSON materials list.
func _build_materials(value: Variant) -> bool:
	_materials = {}
	if value is not Dictionary:
		_fail("materials", "must be an object")
		return false
	for material_name: String in value:
		var location := "materials.%s" % material_name
		var definition: Variant = value[material_name]
		if definition is not Dictionary:
			_fail(location, "must be an object")
			return false
		if not _check_fields(definition, location, MATERIAL_FIELDS):
			return false
		_materials[material_name] = _new_material(material_name, Color.html(definition["color"]))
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
		_fail(path, "cannot pack the scene, %s" % error_string(result))
		return false
	return _save(scene, path)


## Returns mesh with its surfaces in the order of the JSON materials list, the default material last,
## each named after its material.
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


## Saves the parts tree as a glTF file, one glTF node per node. The extension of path picks .glb or .gltf.
func save_gltf(tree: Node3D, path: String) -> bool:
	error = ""
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var result := document.append_from_scene(tree, state)
	if result == OK:
		result = document.write_to_filesystem(state, path)
	if result != OK:
		_fail(path, "cannot save the glTF file, %s" % error_string(result))
	return result == OK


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
		_fail(path, "cannot save, %s" % error_string(result))
	return result == OK


## Builds the node described by data, including its children. Returns null on failure.
## location is the position of data in the JSON, such as solid.nodes[1].
func _build_node(data: Variant, location: String) -> CSGShape3D:
	if data is not Dictionary:
		_fail(location, "must be an object")
		return null
	if not data.has("type"):
		_fail(location + ".type", "missing required field")
		return null
	if not nodes.has(data["type"]):
		_fail(location + ".type", "unknown type: %s" % [data["type"]])
		return null

	var definition: Dictionary = nodes[data["type"]]
	if not _check_node(data, location, definition):
		return null
	var node: CSGShape3D = definition.build.call(data, location)
	_apply_common(node, data)

	if error != "":
		node.free()
		return null
	return node


## Checks the fields of a node against its definition.
func _check_node(data: Dictionary, location: String, definition: Dictionary) -> bool:
	var fields: Dictionary = COMMON_FIELDS.merged(definition.fields)
	var span: bool = definition.has("span_fields") and (data.has("from") or data.has("to"))
	if span:
		var span_fields: Dictionary = SPAN_COMMON_FIELDS.merged(definition.span_fields)
		for key: String in data:
			if fields.has(key) and not span_fields.has(key):
				_fail("%s.%s" % [location, key], "cannot be used with from and to")
				return false
		fields = span_fields
	if definition.has("check") and not definition.check.call(data, location):
		return false
	if not _check_fields(data, location, fields):
		return false
	if span and _to_vector3(data["from"]).is_equal_approx(_to_vector3(data["to"])):
		_fail(location + ".to", "cannot be the same point as from")
		return false
	return true


## Checks that data has every required field, no unknown ones, and valid values.
func _check_fields(data: Dictionary, location: String, fields: Dictionary) -> bool:
	for key: String in data:
		if not fields.has(key):
			_fail("%s.%s" % [location, key], "unknown field")
			return false
	for key: String in fields:
		var field: Dictionary = fields[key]
		if not data.has(key):
			if field.get("required", false):
				_fail("%s.%s" % [location, key], "missing required field")
				return false
			continue
		var reason: String = types[field.type].check.call(data[key], field)
		if reason != "":
			_fail("%s.%s" % [location, key], reason)
			return false
	return true


## Checks that a cylinder has either radius or both bottomRadius and topRadius, and that segments is not 3.
func _check_cylinder(data: Dictionary, location: String) -> bool:
	var has_radii := data.has("bottomRadius") or data.has("topRadius")
	if has_radii and data.has("radius"):
		_fail(location + ".radius", "cannot be used with bottomRadius and topRadius")
		return false
	for key: String in ["bottomRadius", "topRadius"] if has_radii else ["radius"]:
		if not data.has(key):
			_fail("%s.%s" % [location, key], "missing required field")
			return false
	if has_radii and _is_zero(data["bottomRadius"]) and _is_zero(data["topRadius"]):
		_fail(location + ".topRadius", "cannot be 0 when bottomRadius is 0")
		return false
	if _is_number(data.get("segments")) and data["segments"] == 3:
		_fail(location + ".segments", "must be at least 4; for a triangular prism, use frustum with one side of top set to 0")
		return false
	return true


func _check_number(value: Variant, field: Dictionary) -> String:
	if not _is_number(value) or not _in_range(value, field):
		if field.has("above") and field.has("max"):
			return "must be a number more than %s and at most %s" % [field.above, field.max]
		if field.has("above"):
			return "must be a number more than %s" % field.above
		if field.has("min"):
			return "must be a number of at least %s" % field.min
		return "must be a number"
	return ""


func _check_count(value: Variant, field: Dictionary) -> String:
	if _is_number(value) and value == floorf(value) and _in_range(value, field):
		return ""
	if field.has("min"):
		return "must be a whole number of at least %s" % field.min
	return "must be a whole number"


func _check_vector(value: Variant, field: Dictionary, size: int) -> String:
	if value is not Array or value.size() != size or not value.all(_is_number):
		return "must be %d numbers" % size
	if not value.all(_in_range.bind(field)):
		return "must be more than %s" % field.above if field.has("above") else "must be at least %s" % field.min
	return ""


func _check_text(value: Variant, _field: Dictionary) -> String:
	return "" if value is String and value != "" else "must be a non-empty string"


func _check_color(value: Variant, _field: Dictionary) -> String:
	if value is String and value.length() == 7 and value.begins_with("#") and Color.html_is_valid(value):
		return ""
	return "must be \"#rrggbb\""


func _check_material(value: Variant, _field: Dictionary) -> String:
	return "" if _materials.has(value) else "not a name in materials: %s" % [value]


func _check_axes(value: Variant, _field: Dictionary) -> String:
	if value is Array and not value.is_empty() and value.all(func(axis: Variant) -> bool: return axis in AXES):
		var unique := {}
		for axis: String in value:
			unique[axis] = true
		if unique.size() == value.size():
			return ""
	return "must be an array of \"x\", \"y\", \"z\", not empty, no repeats"


func _check_bool(value: Variant, _field: Dictionary) -> String:
	return "" if value is bool else "must be true or false"


## Checks that value is at least 2 points that are not the same as their neighbors and do not turn straight back.
func _check_path(value: Variant, _field: Dictionary) -> String:
	if value is Dictionary:
		return _check_outline_shape(value)
	if value is not Array or value.size() < 2:
		return "must be an array of at least 2 points [x, y, z]"
	for point: Variant in value:
		if point is not Array or point.size() != 3 or not point.all(_is_number):
			return "each point must be 3 numbers [x, y, z]"
	var points := _to_path(value)
	for i in points.size() - 1:
		if points[i].is_equal_approx(points[i + 1]):
			return "point %d is the same as the next one" % i
	for i in range(1, points.size() - 1):
		if _turns_back(points[i - 1], points[i], points[i + 1]):
			return "the path turns straight back at point %d" % i
	return ""


## Checks that closed, cornerRadius and cornerSegments go with a path of points, and that a closed path can join its ends.
func _check_sweep(data: Dictionary, location: String) -> bool:
	var path: Variant = data.get("path")
	if path is Dictionary:
		for key: String in ["closed", "cornerRadius", "cornerSegments"]:
			if data.has(key):
				_fail("%s.%s" % [location, key], "only works with a path of points; a path shape is always closed and keeps its own corners")
				return false
	var closed: Variant = data.get("closed", false)
	if path is not Array or closed is not bool or not closed or _check_path(path, {}) != "":
		return true
	var points := _to_path(path)
	var count := points.size()
	if count < 3:
		_fail(location + ".path", "a closed path needs at least 3 points")
		return false
	if points[0].is_equal_approx(points[-1]):
		_fail(location + ".path", "the last point is the same as the first; a closed path joins them by itself")
		return false
	for i in [0, count - 1]:
		if _turns_back(points[posmod(i - 1, count)], points[i], points[(i + 1) % count]):
			_fail(location + ".path", "the path turns straight back at point %d" % i)
			return false
	return true


## Checks that every point of a spin's polygon has x of 0 or more.
func _check_spin(data: Dictionary, location: String) -> bool:
	var polygon: Variant = data.get("polygon")
	if polygon is Dictionary:
		_fail(location + ".polygon", "must be points; a shape is centered on the axis and would cross it")
		return false
	if polygon is not Array or _check_polygon(polygon, {}) != "":
		return true
	for i in polygon.size():
		if polygon[i][0] < 0:
			_fail(location + ".polygon", "point %d has x below 0; the section must stay on one side of the axis" % i)
			return false
	return true


## Returns true if the path from a through b to c reverses its direction at b.
func _turns_back(a: Vector3, b: Vector3, c: Vector3) -> bool:
	return a.direction_to(b).dot(b.direction_to(c)) < -0.9999


## Checks that value is at least 3 distinct points with an area, whose edges only meet their neighbors.
func _check_polygon(value: Variant, _field: Dictionary) -> String:
	if value is Dictionary:
		return _check_outline_shape(value)
	if value is not Array or value.size() < 3:
		return "must be an array of at least 3 points [x, y]"
	for point: Variant in value:
		if point is not Array or point.size() != 2 or not point.all(_is_number):
			return "each point must be 2 numbers [x, y]"
	var points := _to_polygon(value)
	for i in points.size():
		if points[i].is_equal_approx(points[(i + 1) % points.size()]):
			return "point %d is the same as the next one" % i
	var count := points.size()
	for i in count:
		for j in range(i + 2, count):
			# Edges i and i + 1 share a point, and so do the last edge and the first.
			if i == 0 and j == count - 1:
				continue
			var crossing: Variant = Geometry2D.segment_intersects_segment(
					points[i], points[(i + 1) % count], points[j], points[(j + 1) % count])
			if crossing != null:
				return "the edge from point %d crosses the edge from point %d" % [i, j]
	if is_zero_approx(_polygon_area(points)):
		return "the outline has no area"
	if Geometry2D.triangulate_polygon(points).is_empty():
		return "the outline cannot be filled; check for points on top of other edges"
	return ""


## Checks that value names exactly one shape of OUTLINE_SHAPES and has valid fields for it.
func _check_outline_shape(value: Dictionary) -> String:
	var names := OUTLINE_SHAPES.keys().filter(func(shape: String) -> bool: return value.has(shape))
	if names.size() != 1:
		return "must be points, or an object with one of %s" % ", ".join(OUTLINE_SHAPES.keys())
	var fields: Dictionary = OUTLINE_SHAPES[names[0]].fields
	for key: String in value:
		if not fields.has(key):
			return "%s: unknown field" % key
	for key: String in fields:
		if value.has(key):
			var reason: String = types[fields[key].type].check.call(value[key], fields[key])
			if reason != "":
				return "%s: %s" % [key, reason]
	if names[0] == "rect" and value.get("radius", 0) > minf(value["rect"][0], value["rect"][1]) / 2.0:
		return "radius: must be at most half the shorter side of rect"
	return ""


func _polygon_area(points: PackedVector2Array) -> float:
	var twice := 0.0
	for i in points.size():
		twice += points[i].cross(points[(i + 1) % points.size()])
	return twice / 2.0


func _check_object(value: Variant, _field: Dictionary) -> String:
	return "" if value is Dictionary else "must be an object"


func _check_nodes(value: Variant, _field: Dictionary) -> String:
	return "" if value is Array and not value.is_empty() else "must be a non-empty array"


## Returns true if value meets the min, above and max limits of field.
func _in_range(value: float, field: Dictionary) -> bool:
	return (
		(not field.has("min") or value >= field.min)
		and (not field.has("above") or value > field.above)
		and (not field.has("max") or value <= field.max)
	)


func _is_number(value: Variant) -> bool:
	return value is float or value is int


func _is_zero(value: Variant) -> bool:
	return _is_number(value) and value == 0


func _build_box(data: Dictionary, _location: String) -> CSGShape3D:
	var mesh := BoxMesh.new()
	if data.has("from"):
		var section := _to_vector2(data["size"])
		mesh.size = Vector3(section.x, _to_length(data), section.y)
	else:
		mesh.size = _to_vector3(data["size"])
	return _mesh_node(mesh, data)


## Builds a cylinder, a cone or a prism, depending on the radii and segments.
func _build_cylinder(data: Dictionary, _location: String) -> CSGShape3D:
	var mesh := CylinderMesh.new()
	mesh.bottom_radius = data.get("radius", data.get("bottomRadius"))
	mesh.top_radius = data.get("radius", data.get("topRadius"))
	mesh.height = _to_length(data)
	mesh.radial_segments = int(data.get("segments", DEFAULT_SEGMENTS))
	return _mesh_node(mesh, data)


func _build_sphere(data: Dictionary, _location: String) -> CSGShape3D:
	var mesh := SphereMesh.new()
	mesh.radius = data["radius"]
	mesh.height = mesh.radius * 2.0
	mesh.radial_segments = int(data.get("segments", DEFAULT_SEGMENTS))
	var rings := int(data.get("rings", maxi(int(mesh.radial_segments / 2.0), 2)))
	# JSON counts the bands from pole to pole, Godot counts the edge loops between them.
	mesh.rings = rings - 1
	return _mesh_node(mesh, data)


func _build_frustum(data: Dictionary, _location: String) -> CSGShape3D:
	var mesh := Frustum.new()
	mesh.bottom = _to_vector2(data["bottom"])
	mesh.top = _to_vector2(data["top"])
	mesh.height = _to_length(data)
	mesh.top_offset = _to_vector2(data.get("topOffset", [0, 0]))
	return _mesh_node(mesh, data)


func _build_extrude(data: Dictionary, _location: String) -> CSGShape3D:
	var mesh := Extrude.new()
	mesh.polygon = _to_polygon(data["polygon"])
	mesh.depth = data["depth"]
	return _mesh_node(mesh, data)


## Builds a sweep; a path shape becomes a closed path in the xy plane whose section y points along +z.
func _build_sweep(data: Dictionary, _location: String) -> CSGShape3D:
	var mesh := Sweep.new()
	mesh.polygon = _to_polygon(data["polygon"])
	var path: Variant = data["path"]
	if path is Dictionary:
		var points := PackedVector3Array()
		for point in _to_polygon(path):
			points.append(Vector3(point.x, point.y, 0.0))
		mesh.path = points
		mesh.closed = true
		mesh.up = Vector3.BACK
	else:
		mesh.path = _to_path(path)
		mesh.closed = data.get("closed", false)
		mesh.corner_radius = data.get("cornerRadius", 0)
		mesh.corner_segments = int(data.get("cornerSegments", 4))
	return _mesh_node(mesh, data)


func _build_spin(data: Dictionary, _location: String) -> CSGShape3D:
	var mesh := Spin.new()
	mesh.polygon = _to_polygon(data["polygon"])
	mesh.degrees = data.get("degrees", 360)
	mesh.segments = int(data.get("segments", DEFAULT_SEGMENTS))
	return _mesh_node(mesh, data)


func _mesh_node(mesh: Mesh, data: Dictionary) -> CSGMesh3D:
	var node := CSGMesh3D.new()
	node.mesh = mesh
	node.material = _materials[data["material"]] if data.has("material") else _default_material
	return node


## Builds a combiner that applies operation to every child after the first.
func _build_combiner(data: Dictionary, location: String, operation: CSGShape3D.Operation) -> CSGShape3D:
	var combiner := CSGCombiner3D.new()
	_add_nodes(combiner, data["nodes"], location + ".nodes", operation)
	return combiner


func _add_nodes(parent: CSGShape3D, children: Array, location: String, operation: CSGShape3D.Operation) -> void:
	for i: int in children.size():
		var child := _build_node(children[i], "%s[%d]" % [location, i])
		if child == null:
			return
		if i > 0:
			child.operation = operation
		parent.add_child(child, true)


## Builds a CSGCombiner3D that holds a CSGCombiner3D for each copy of an array or radial.
func _build_array(data: Dictionary, location: String) -> CSGShape3D:
	var combiner := CSGCombiner3D.new()
	for copy in _array_copies(data, true):
		combiner.add_child(copy, true)
		_add_nodes(copy as CSGShape3D, data["nodes"], location + ".nodes", CSGShape3D.OPERATION_UNION)
	return combiner


## Builds a CSGMirror3D that holds the union of nodes.
func _build_mirror(data: Dictionary, location: String) -> CSGShape3D:
	var mirror := Mirror.new()
	for axis: String in data["axes"]:
		mirror.axes |= 1 << AXES.find(axis)
	_add_nodes(mirror, data["nodes"], location + ".nodes", CSGShape3D.OPERATION_UNION)
	return mirror


## Builds a CSGPaint3D that changes the material of body inside region.
func _build_paint(data: Dictionary, location: String) -> CSGShape3D:
	var paint := Paint.new()
	paint.material = _materials[data["material"]]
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


func _apply_common(node: Node3D, data: Dictionary) -> void:
	node.name = data.get("name", data["type"])
	if data.has("position"):
		node.position = _to_vector3(data["position"])
	if data.has("rotation"):
		node.rotation_degrees = _to_vector3(data["rotation"])
	if data.has("from"):
		node.transform = _between(_to_vector3(data["from"]), _to_vector3(data["to"]))


## Returns the height of a shape, or the distance between its end points if it has them.
func _to_length(data: Dictionary) -> float:
	if data.has("from"):
		return _to_vector3(data["from"]).distance_to(_to_vector3(data["to"]))
	return data["height"]


## Returns the transform that puts the bottom of a centered shape at from and its top at to.
func _between(from: Vector3, to: Vector3) -> Transform3D:
	var direction := from.direction_to(to)
	# Keep the width (x) level, so that a leaning board lies flat against a wall.
	# A vertical shape has no level direction of its own, so it keeps the x axis.
	var side := Vector3.UP.cross(direction).normalized()
	if side.is_zero_approx():
		side = Vector3.RIGHT
	return Transform3D(Basis(side, direction, side.cross(direction)), (from + to) / 2.0)


func _to_vector2(value: Array) -> Vector2:
	return Vector2(value[0], value[1])


## Returns the points of a polygon field: its points, or the outline of its shape.
func _to_polygon(value: Variant) -> PackedVector2Array:
	if value is Dictionary:
		return _circle_points(value) if value.has("circle") else _rect_points(value)
	var points := PackedVector2Array()
	for point: Array in value:
		points.append(_to_vector2(point))
	return points


func _circle_points(data: Dictionary) -> PackedVector2Array:
	var points := PackedVector2Array()
	var segments := int(data.get("segments", DEFAULT_SEGMENTS))
	for i in segments:
		points.append(Vector2.from_angle(TAU * i / segments) * data["circle"])
	return points


## Returns the corners of a rect, each replaced by an arc when it has a radius, counter-clockwise.
func _rect_points(data: Dictionary) -> PackedVector2Array:
	var half := _to_vector2(data["rect"]) / 2.0
	var radius: float = data.get("radius", 0)
	var segments := int(data.get("segments", 4)) if radius > 0 else 0
	var points := PackedVector2Array()
	var corners := [Vector2(1, 1), Vector2(-1, 1), Vector2(-1, -1), Vector2(1, -1)]
	for corner_index in corners.size():
		var corner: Vector2 = corners[corner_index]
		var center := (half - Vector2(radius, radius)) * corner
		for i in segments + 1:
			var angle := PI / 2.0 * (corner_index + float(i) / maxi(segments, 1))
			var point := center + Vector2.from_angle(angle) * radius
			# A radius of half a side makes the arcs of neighboring corners meet at one point.
			if points.is_empty() or not point.is_equal_approx(points[-1]):
				points.append(point)
	if points.size() > 1 and points[0].is_equal_approx(points[-1]):
		points.remove_at(points.size() - 1)
	return points


func _to_path(value: Array) -> PackedVector3Array:
	var points := PackedVector3Array()
	for point: Array in value:
		points.append(_to_vector3(point))
	return points


func _to_vector3(value: Array) -> Vector3:
	return Vector3(value[0], value[1], value[2])


## Sets the owner of every descendant of node to scene_root.
func _set_owner(node: Node, scene_root: Node) -> void:
	for child in node.get_children():
		child.owner = scene_root
		_set_owner(child, scene_root)


## Records an error, unless one is already recorded.
func _fail(location: String, message: String) -> void:
	if error == "":
		error = "%s: %s" % [location, message]
