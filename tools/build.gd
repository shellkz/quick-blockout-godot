extends SceneTree
## Usage: godot --headless --path . --script res://tools/build.gd -- <json path>
## Builds a JSON model into a .tscn (CSG nodes) and a .mesh (baked ArrayMesh) next to it.
## Exit codes: 0 success, 1 invalid model or I/O failure, 2 wrong usage.

const Builder = preload("res://tools/builder.gd")


func _initialize() -> void:
	quit(await _run(OS.get_cmdline_user_args()))


func _run(args: PackedStringArray) -> int:
	if args.size() != 1:
		printerr("用法：godot --headless --path . --script res://tools/build.gd -- <json 路徑>")
		return 2

	var json_path := args[0]
	var scene_path := json_path.get_basename() + ".tscn"
	var mesh_path := json_path.get_basename() + ".mesh"
	var builder := Builder.new()

	var csg_root := builder.build_csg(json_path)
	if csg_root == null:
		printerr(builder.error)
		return 1
	var scene_saved := builder.save_scene(csg_root, scene_path)
	var mesh: ArrayMesh = null
	if scene_saved:
		mesh = await builder.bake_mesh(self, csg_root)
	csg_root.free()
	if mesh == null or not builder.save_mesh(mesh, mesh_path):
		printerr(builder.error)
		return 1

	print("已寫入 %s" % scene_path)
	print("已寫入 %s" % mesh_path)
	return 0
