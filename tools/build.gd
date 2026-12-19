extends SceneTree
## Usage: godot --headless --path . --script res://tools/build.gd -- <json path> [--csg]
## Builds a JSON model into files next to it:
## - .mesh: the baked mesh, always overwritten.
## - .tscn: a MeshInstance3D that uses the mesh, only created if it does not exist.
## - _csg.tscn: the CSG nodes, only with --csg, always overwritten.
## Exit codes: 0 success, 1 invalid model or I/O failure, 2 wrong usage.

const Builder = preload("res://tools/builder.gd")


func _initialize() -> void:
	quit(await _run(OS.get_cmdline_user_args()))


func _run(args: PackedStringArray) -> int:
	var paths: Array[String] = []
	var with_csg := false
	for arg in args:
		if arg == "--csg":
			with_csg = true
		elif arg.begins_with("--"):
			printerr("不認得的選項：%s" % arg)
			return 2
		else:
			paths.append(arg)
	if paths.size() != 1:
		printerr("用法：godot --headless --path . --script res://tools/build.gd -- <json 路徑> [--csg]")
		return 2

	var builder := Builder.new()
	if not await _build(builder, ProjectSettings.localize_path(paths[0]), with_csg):
		printerr(builder.error)
		return 1
	return 0


## Builds one model and writes its files. Returns false on failure, with the reason in builder.error.
func _build(builder: Builder, json_path: String, with_csg: bool) -> bool:
	var base_path := json_path.get_basename()
	var csg_root := builder.build_csg(json_path)
	if csg_root == null:
		return false
	var model_name := csg_root.name

	# Save the CSG nodes before baking, so that they can be inspected even if baking fails.
	if with_csg:
		if not builder.save_scene(csg_root, base_path + "_csg.tscn"):
			csg_root.free()
			return false
		print("已寫入 %s_csg.tscn" % base_path)

	var mesh: ArrayMesh = await builder.bake_mesh(self, csg_root)
	csg_root.free()
	if mesh == null or not builder.save_mesh(mesh, base_path + ".mesh"):
		return false
	print("已寫入 %s.mesh" % base_path)

	var scene_path := base_path + ".tscn"
	if FileAccess.file_exists(scene_path):
		print("已存在，保留不動 %s" % scene_path)
		return true
	var instance := MeshInstance3D.new()
	instance.name = model_name
	instance.mesh = mesh
	var scene_saved := builder.save_scene(instance, scene_path)
	instance.free()
	if scene_saved:
		print("已寫入 %s" % scene_path)
	return scene_saved
