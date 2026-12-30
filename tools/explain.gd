extends RefCounted
## Builds the explain text: the command usage and the model format, for an LLM or a person writing a model.
## The node and field lists come from the definitions in builder.gd.

const Builder = preload("res://tools/builder.gd")
const EXAMPLE_PATH := "res://tools/examples/stool.json"

const INTRO := """quick-blockout: turns a JSON model made of simple shapes into a Godot mesh and scene.

USAGE
  quick-blockout <absolute path of the JSON>             build the model
  quick-blockout <absolute path of the JSON> --preview   build it and render a preview image
  quick-blockout <absolute path of the JSON> --gltf      build it and also write a .glb file
  quick-blockout explain                                 print this text
  The options can be combined, such as --gltf --preview.

Writes next to the JSON:
  <file name>.mesh          the baked mesh, overwritten every time
  <file name>.tscn          a MeshInstance3D that uses the mesh; kept if it exists, so the user's settings stay
  <file name>.glb           with --gltf: the mesh as glTF for other 3D tools, overwritten every time
  <file name>_preview.png   with --preview: four orthographic views over a ground grid (y = 0):
                            two from above at 45 degrees, then the front (from +z) and the side (from +x).
                            The label of each view gives the grid spacing. Look at it to check that
                            parts touch, face the right way and have the right proportions.
Exit code: 0 success, 1 invalid model or file error, 2 wrong command, 3 built but the preview failed.
An error starts with where it is in the JSON, for example "solid.nodes[1].size: must be 3 numbers".
Fix that spot and build again.

WORLD
- Units are meters. y is up; the ground is y = 0. The model's front faces +z.
- Every shape is centered on its own origin; position moves its center. To stand a shape on the
  ground, set its center y to half its height. extrude and sweep are the exceptions: their points
  are used as written; only the thickness of an extrude is centered.
- rotation turns a shape about its origin. Draw extrude and sweep points near the origin if they
  will be rotated, or they swing away.
- position and rotation of a child are relative to its parent's origin.

FILE
  {"materials": {...}, "solid": <node>}
  solid is the whole model, usually a group; its name is the model's name.
  Each node is an object: type says what it is, and its fields sit next to type.

MATERIALS
- Colors are only written in materials, such as "materials": {"wood": {"color": "#8a5a36"}};
  shapes refer to them with "material": "wood".
- Shapes without material get the default beige.
- Each material is one surface of the mesh, in the order of materials, with the default last.
  Users replace materials in Godot by surface order, so add new materials at the end and keep
  the order.
"""

const RULES := """ROTATION
- rotation is [x, y, z] in degrees about the parent's axes, applied Z first, then X, then Y:
  tilt the shape first, then turn it to face a direction.
- A positive angle turns counter-clockwise, seen from the + end of the axis.
- A cylinder laid down points its top toward:
    [90, 0, 0] -> +z    [-90, 0, 0] -> -z
    [0, 0, -90] -> +x   [0, 0, 90] -> -x
- [0, 45, 0] turns about the vertical axis. Prefer turning about one axis.

FROM / TO: place a box, cylinder or frustum by two points
- The length runs from from to to; the end faces are centered on the two points and square to
  the line.
- They replace position, rotation, height and topOffset; writing those too is an error.
  A box's size becomes [width, thickness].
- A cylinder's bottomRadius and a frustum's bottom are at from.
- The width stays level, so a board leaning on a wall lies flat against it. When the line is
  vertical, the width runs along x.
- Use them for anything slanted: poles, boards, braces, pipes. No angles to work out. Sink both
  ends a little into what they rest on, or the slanted end faces leave a gap.

TIPS
- A blockout is a few big shapes, not detail. Keep sizes close to real.
- Shapes that should join must overlap a little (0.01 to 0.05 m).
- A cutter must poke out past the surface it cuts (about 0.05 m), or a thin skin is left.
- A subtract only cuts its own body. If another part overlaps the spot, the hole shows that part:
  cut it with the same shape too.
- Use frustum for sloped roofs, not rotation.
- To color a part: give a separate part its own material; for a recessed face, use the cutter's
  material; only when neither works, use paint.
"""


## Returns the whole explain text.
static func text() -> String:
	var builder := Builder.new()
	var parts: Array[String] = [INTRO]
	parts.append(_types(builder.types))
	parts.append(_outline_shapes(Builder.OUTLINE_SHAPES))
	parts.append("FIELDS OF EVERY NODE\n%s\n" % _fields(Builder.COMMON_FIELDS, "  "))
	parts.append("FIELDS OF EVERY NODE PLACED BY FROM / TO\n%s\n" % _fields(Builder.SPAN_COMMON_FIELDS, "  "))
	parts.append(_nodes(builder.nodes))
	parts.append(RULES)
	parts.append("EXAMPLE\n" + FileAccess.get_file_as_string(EXAMPLE_PATH))
	return "\n".join(parts)


static func _types(types: Dictionary) -> String:
	var lines: Array[String] = ["VALUE TYPES"]
	for type_name: String in types:
		lines.append("  %-9s %s" % [type_name, types[type_name].description])
	return "\n".join(lines) + "\n"


static func _outline_shapes(shapes: Dictionary) -> String:
	var lines: Array[String] = [
		"OUTLINE SHAPES: a polygon or path can be one of these objects instead of points, centered on [0, 0];",
		"move it with the node's position, such as \"polygon\": {\"rect\": [0.3, 0.2], \"radius\": 0.05}",
	]
	for shape_name: String in shapes:
		lines.append("  %s: %s" % [shape_name, shapes[shape_name].description])
		lines.append(_fields(shapes[shape_name].fields, "    "))
	return "\n".join(lines) + "\n"


static func _nodes(nodes: Dictionary) -> String:
	var lines: Array[String] = ["NODES"]
	for type_name: String in nodes:
		var definition: Dictionary = nodes[type_name]
		lines.append("%s: %s" % [type_name, definition.description])
		lines.append(_fields(definition.fields, "  "))
		if definition.has("span_fields"):
			lines.append("  Placed by from / to:")
			lines.append(_fields(definition.span_fields, "    "))
		lines.append("")
	return "\n".join(lines)


## Returns one line per field, each starting with indent, such as "  size: vec3, required, > 0. Lengths along x, y, z".
static func _fields(fields: Dictionary, indent: String) -> String:
	var lines: Array[String] = []
	for key: String in fields:
		var field: Dictionary = fields[key]
		var notes: Array[String] = [field.type]
		if field.get("required", false):
			notes.append("required")
		if field.has("above"):
			notes.append("> %s" % field.above)
		if field.has("min"):
			notes.append(">= %s" % field.min)
		if field.has("max"):
			notes.append("<= %s" % field.max)
		if field.has("default"):
			notes.append("default %s" % field.default)
		lines.append("%s%s: %s. %s" % [indent, key, ", ".join(notes), field.description])
	return "\n".join(lines)
