class_name QuickBlockoutCli extends SceneTree
## Usage: quick-blockout <absolute json path> [--gltf] [--preview], or quick-blockout explain
## In this repo: godot --headless --path . --script res://tools/build.gd <absolute json path> [--gltf] [--preview] [--csg]
## Builds a JSON model into files next to it:
## - .mesh: the baked mesh, always overwritten.
## - .tscn: a MeshInstance3D that uses the mesh, only created if it does not exist.
## - .glb: the mesh as glTF, only with --gltf, always overwritten.
## - _preview.png: four views of the mesh, only with --preview, always overwritten.
## - _csg.tscn: the CSG nodes, only with --csg, always overwritten.
## Exit codes: 0 success, 1 invalid model or I/O failure, 2 wrong usage, 3 built but the preview failed.
## --render-preview <mesh path> <png path> is internal: the process started for --preview renders with it.

const Builder = preload("res://tools/builder.gd")
const Explain = preload("res://tools/explain.gd")
const PreviewScene = preload("res://scene/preview.tscn")


func _initialize() -> void:
	quit(await _run(_user_args(OS.get_cmdline_args())))


## Returns args without --script and its path.
func _user_args(args: PackedStringArray) -> PackedStringArray:
	var result := PackedStringArray()
	var i := 0
	while i < args.size():
		if args[i] == "--script" or args[i] == "-s":
			i += 2
			continue
		result.append(args[i])
		i += 1
	return result


func _run(args: PackedStringArray) -> int:
	if args == PackedStringArray(["explain"]):
		print(Explain.text())
		return 0
	if args.size() == 3 and args[0] == "--render-preview":
		var preview := PreviewScene.instantiate()
		root.add_child(preview)
		var rendered: bool = await preview.render(args[1], args[2])
		if not rendered:
			printerr(preview.error)
		preview.queue_free()
		return 0 if rendered else 1

	var paths: Array[String] = []
	var with_csg := false
	var with_gltf := false
	var with_preview := false
	for arg in args:
		if arg == "--csg":
			with_csg = true
		elif arg == "--gltf":
			with_gltf = true
		elif arg == "--preview":
			with_preview = true
		elif arg.begins_with("--"):
			printerr("unknown option: %s" % arg)
			return 2
		else:
			paths.append(arg)
	if paths.size() != 1:
		printerr("usage: quick-blockout <absolute path of the JSON> [--gltf] [--preview]\nformat help: quick-blockout explain")
		return 2

	var json_path := paths[0].replace("\\", "/")
	if not _is_os_absolute(json_path):
		printerr("the JSON path must be absolute, such as C:/Game/props/car/car.json: %s" % paths[0])
		return 2

	var builder := Builder.new()
	if not await _build(builder, json_path, with_csg, with_gltf):
		printerr(builder.error)
		return 1
	if with_preview and not _preview(json_path.get_basename()):
		return 3
	return 0


## Returns true if path is an absolute path of the file system, not res:// or user://.
func _is_os_absolute(path: String) -> bool:
	return path.is_absolute_path() and not path.begins_with("res://") and not path.begins_with("user://")


## Builds one model and writes its files. Returns false on failure, with the reason in builder.error.
func _build(builder: Builder, json_path: String, with_csg: bool, with_gltf: bool) -> bool:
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
		print("wrote %s_csg.tscn" % base_path)

	var mesh: ArrayMesh = await builder.bake_mesh(self, csg_root)
	csg_root.free()
	if mesh == null or not builder.save_resource(mesh, base_path + ".mesh"):
		return false
	print("wrote %s.mesh" % base_path)

	if with_gltf:
		if not builder.save_gltf(model_name, mesh, base_path + ".glb"):
			return false
		print("wrote %s.glb" % base_path)

	var scene_path := base_path + ".tscn"
	if FileAccess.file_exists(scene_path):
		print("kept the existing %s" % scene_path)
		return true
	var scene := builder.build_scene(model_name, base_path.get_file() + ".mesh")
	var scene_saved := builder.save_scene(scene, scene_path)
	scene.free()
	if scene_saved:
		print("wrote %s" % scene_path)
	return scene_saved


## Renders base_path.mesh into base_path_preview.png in a new process of this program. Returns false on failure.
func _preview(base_path: String) -> bool:
	# This process has no renderer, so the new one starts with a display driver that renders.
	var png_path := base_path + "_preview.png"
	if FileAccess.file_exists(png_path):
		DirAccess.remove_absolute(png_path)
	var args := PackedStringArray()
	if not OS.has_feature("template"):
		args.append_array(["--path", ProjectSettings.globalize_path("res://"), "--script", "res://tools/build.gd"])
	args.append_array(["--display-driver", _display_driver(), "--resolution", "160x120",
			"--render-preview", base_path + ".mesh", png_path])
	var output := []
	var code := OS.execute(OS.get_executable_path(), args, output, true)
	if code != 0 or not FileAccess.file_exists(png_path):
		printerr("preview failed (exit code %d)" % code)
		var lines := "".join(output).strip_edges().split("\n")
		for line in lines.slice(maxi(lines.size() - 5, 0)):
			printerr("  " + line)
		return false
	print("wrote %s" % png_path)
	return true


## Returns the name of the display driver that renders on this platform.
func _display_driver() -> String:
	match OS.get_name():
		"Windows":
			return "windows"
		"macOS":
			return "macos"
		_:
			return "x11"
