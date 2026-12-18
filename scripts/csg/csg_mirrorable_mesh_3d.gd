@tool
class_name CSGMirrorableMesh3D
extends CSGMesh3D
## CSGMesh3D that can be mirrored with a negative scale.
##
## Set the shape in source_mesh; mesh is derived from it.

@export var source_mesh: Mesh:
	set(value):
		if source_mesh == value:
			return
		if source_mesh != null:
			source_mesh.changed.disconnect(_update_mesh)
		source_mesh = value
		if source_mesh != null:
			source_mesh.changed.connect(_update_mesh)
		_update_mesh()

var _flipped := false


func _init() -> void:
	set_notify_local_transform(true)


func _notification(what: int) -> void:
	if what in [NOTIFICATION_LOCAL_TRANSFORM_CHANGED, NOTIFICATION_PARENTED] and _flipped != _needs_flip():
		_update_mesh()


func _validate_property(property: Dictionary) -> void:
	# Hide mesh from the inspector and from saved scenes.
	if property.name == "mesh":
		property.usage = PROPERTY_USAGE_NONE


func _needs_flip() -> bool:
	# A mirrored operand needs reversed triangles, or CSG treats it as inside out.
	# A root shape does not: the renderer already handles its negative scale.
	return get_parent() is CSGShape3D and transform.basis.determinant() < 0.0


func _update_mesh() -> void:
	_flipped = _needs_flip()
	mesh = _reversed(source_mesh) if _flipped and source_mesh != null else source_mesh


static func _reversed(source: Mesh) -> ArrayMesh:
	var result := ArrayMesh.new()
	for surface in source.get_surface_count():
		var arrays := source.surface_get_arrays(surface)
		var indices := PackedInt32Array()
		if arrays[Mesh.ARRAY_INDEX] != null:
			indices = arrays[Mesh.ARRAY_INDEX]
		if indices.is_empty():
			indices = PackedInt32Array(range(arrays[Mesh.ARRAY_VERTEX].size()))
		for i in range(0, indices.size(), 3):
			var second := indices[i + 1]
			indices[i + 1] = indices[i + 2]
			indices[i + 2] = second
		arrays[Mesh.ARRAY_INDEX] = indices
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		result.surface_set_material(surface, source.surface_get_material(surface))
	return result
