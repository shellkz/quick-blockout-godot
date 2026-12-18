@tool
class_name CSGMirror3D
extends CSGCombiner3D
## Combines its children with their mirror images across one or more axis planes.
##
## The mirror images are internal nodes: hidden from the scene tree and not saved.
## They follow the children in the editor, and are generated once in _ready at runtime.

const MirrorableMesh = preload("res://scripts/csg/csg_mirrorable_mesh_3d.gd")

## Axes to mirror along. Each extra axis doubles the number of shapes.
@export_flags("X", "Y", "Z") var axes: int = 1

var _copy: CSGCombiner3D
var _synced_hash := 0


func _ready() -> void:
	_sync()
	set_process(Engine.is_editor_hint())


func _process(_delta: float) -> void:
	if _synced_hash != _describe(self).hash():
		_sync()


func _sync() -> void:
	_synced_hash = _describe(self).hash()
	if _copy != null:
		_copy.free()
	_copy = CSGCombiner3D.new()
	_add_reflections(self, _copy, Transform3D.IDENTITY)
	add_child(_copy, false, INTERNAL_MODE_BACK)


## Returns everything that affects the mirror images, for change detection.
static func _describe(node: CSGShape3D) -> Array:
	var children := []
	for child in node.get_children():
		if child is CSGShape3D:
			children.append([child.transform, child.operation, child.visible, _describe(child)])
	var shape: Mesh = _source_mesh(node) if node is CSGMesh3D else null
	return [
		node.get_class(),
		shape.get_instance_id() if shape != null else 0,
		node.material.get_instance_id() if node is CSGMesh3D and node.material != null else 0,
		node.axes if node is CSGMirror3D else -1,
		children,
	]


## Returns one reflection for every combination of the given axes.
static func _reflections(mirror_axes: int) -> Array[Transform3D]:
	var result: Array[Transform3D] = []
	for combination in range(1, 8):
		if combination & mirror_axes != combination:
			continue
		var scaling := Vector3.ONE
		for i in 3:
			if combination & (1 << i):
				scaling[i] = -1.0
		result.append(Transform3D(Basis.from_scale(scaling), Vector3.ZERO))
	return result


## Adds one mirrored copy of the children of node per reflection, each also transformed by mirror.
static func _add_reflections(node: CSGMirror3D, to: Node, mirror: Transform3D) -> void:
	for reflection in _reflections(node.axes):
		var side := CSGCombiner3D.new()
		_add_mirrored_children(node, side, mirror * reflection)
		to.add_child(side)


static func _add_mirrored_children(from: Node, to: Node, mirror: Transform3D) -> void:
	for child in from.get_children():
		if child is CSGShape3D:
			to.add_child(_mirrored(child, mirror))


## Returns a copy of node and its descendants, mirrored by mirror.
static func _mirrored(node: CSGShape3D, mirror: Transform3D) -> CSGShape3D:
	var copy: CSGShape3D
	if node is CSGMesh3D and not _has_shapes(node):
		copy = _mesh_copy(node, mirror * node.transform)
	else:
		copy = CSGCombiner3D.new()
		# Keep the combiner unmirrored and pass the mirror down to the leaves:
		# CSG turns inside out when a combiner has a negative scale.
		copy.transform = mirror * node.transform * mirror
		if node is CSGMesh3D:
			# The mesh itself is the first operand, before its child shapes.
			copy.add_child(_mesh_copy(node, mirror))
		elif node is not CSGCombiner3D:
			push_warning("CSGMirror3D 不支援 %s（%s），請改用 CSGMesh3D" % [node.get_class(), node.name])
		_add_mirrored_children(node, copy, mirror)
		if node is CSGMirror3D:
			_add_reflections(node, copy, mirror)
	copy.operation = node.operation
	copy.visible = node.visible
	return copy


static func _mesh_copy(node: CSGMesh3D, copy_transform: Transform3D) -> CSGMesh3D:
	var copy := MirrorableMesh.new()
	copy.transform = copy_transform
	copy.source_mesh = _source_mesh(node)
	copy.material = node.material
	return copy


static func _source_mesh(node: CSGMesh3D) -> Mesh:
	return node.source_mesh if node is MirrorableMesh else node.mesh


static func _has_shapes(node: Node) -> bool:
	return node.get_children().any(func(child: Node) -> bool: return child is CSGShape3D)
