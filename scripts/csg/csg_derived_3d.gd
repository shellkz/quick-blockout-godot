@tool
@abstract
class_name CSGDerived3D
extends CSGCombiner3D
## Combiner that adds shapes derived from its children, such as their mirror images.
##
## The derived shapes are internal nodes: hidden from the scene tree and not saved.
## They follow the children in the editor, and are generated once in _ready at runtime.

const MirrorableMesh = preload("res://scripts/csg/csg_mirrorable_mesh_3d.gd")

var _derived: CSGCombiner3D
var _synced_hash := 0


func _ready() -> void:
	_sync()
	set_process(Engine.is_editor_hint())


func _process(_delta: float) -> void:
	if _synced_hash != _describe(self).hash():
		_sync()


## Adds the derived shapes to a combiner, mirrored by mirror.
## If override is not null, it replaces the material of every shape.
@abstract func _add_derived(to: Node, mirror: Transform3D, override: Material) -> void


## Returns the properties that affect the derived shapes, for change detection.
@abstract func _describe_settings() -> Array


## Adds a mirrored copy of everything this node combines: its children and the derived shapes.
func _add_contents(to: Node, mirror: Transform3D, override: Material) -> void:
	_add_child_copies(self, to, mirror, override)
	_add_derived(to, mirror, override)


func _sync() -> void:
	_synced_hash = _describe(self).hash()
	if _derived != null:
		_derived.free()
	_derived = CSGCombiner3D.new()
	_add_derived(_derived, Transform3D.IDENTITY, null)
	add_child(_derived, false, INTERNAL_MODE_BACK)


## Returns everything that affects the derived shapes, for change detection.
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
		node._describe_settings() if node is CSGDerived3D else [],
		children,
	]


static func _add_child_copies(from: Node, to: Node, mirror: Transform3D, override: Material) -> void:
	for child in from.get_children():
		if child is CSGShape3D:
			to.add_child(_copy(child, mirror, override))


## Returns a copy of node and its descendants, mirrored by mirror.
static func _copy(node: CSGShape3D, mirror: Transform3D, override: Material) -> CSGShape3D:
	var copy: CSGShape3D
	if node is CSGMesh3D and not _has_shapes(node):
		copy = _mesh_copy(node, mirror * node.transform, override)
	else:
		copy = CSGCombiner3D.new()
		# Keep the combiner unmirrored and pass the mirror down to the leaves:
		# CSG turns inside out when a combiner has a negative scale.
		copy.transform = mirror * node.transform * mirror
		if node is CSGDerived3D:
			node._add_contents(copy, mirror, override)
		else:
			if node is CSGMesh3D:
				# The mesh itself is the first operand, before its child shapes.
				copy.add_child(_mesh_copy(node, mirror, override))
			elif node is not CSGCombiner3D:
				push_warning("CSGDerived3D 不支援 %s（%s），請改用 CSGMesh3D" % [node.get_class(), node.name])
			_add_child_copies(node, copy, mirror, override)
	copy.operation = node.operation
	copy.visible = node.visible
	return copy


static func _mesh_copy(node: CSGMesh3D, copy_transform: Transform3D, override: Material) -> CSGMesh3D:
	var copy := MirrorableMesh.new()
	copy.transform = copy_transform
	copy.source_mesh = _source_mesh(node)
	copy.material = override if override != null else node.material
	return copy


static func _source_mesh(node: CSGMesh3D) -> Mesh:
	return node.source_mesh if node is MirrorableMesh else node.mesh


static func _has_shapes(node: Node) -> bool:
	return node.get_children().any(func(child: Node) -> bool: return child is CSGShape3D)
