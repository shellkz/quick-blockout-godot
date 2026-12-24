---
name: quick-blockout
description: Build simple 3D blockout models for a Godot project (props, furniture, vehicles, buildings made of boxes, cylinders, spheres and frustums) by writing a JSON model and converting it with the quick-blockout CLI into a .mesh and a .tscn. Use when the user wants a blockout, a placeholder model, or a low-poly prop in Godot, or wants to change a model made this way before.
---

# quick-blockout

The CLI turns a JSON model of simple shapes into a Godot mesh and scene. Godot is not needed to run it.

Executable: `<path to quick-blockout.console.exe>`. Below it is written as `quick-blockout`.

## Once per session

Before writing the first model of a session, run:

```
quick-blockout explain
```

Read all of it. It is the only reference for the JSON format: nodes, fields, coordinates, rotation, materials, tips and an example. Do not guess fields from memory.

Do not run it again while its output is still in your context. Run it again if the conversation was summarized and the details are gone, or if the executable was updated.

## Workflow

1. Write the JSON to `<folder>/<model name>/<model name>.json`. Put it in the user's Godot project if they have one, such as `C:/Game/props/desk/desk.json`.
2. Build it with a preview:
   ```
   quick-blockout C:/Game/props/desk/desk.json --preview
   ```
   The path must be absolute.
3. If it fails, the error starts with the spot in the JSON, such as `solid.nodes[1].size`. Fix that spot and build again.
4. Look at `<model name>_preview.png` next to the JSON. Check that parts touch, nothing floats, things face the right way, and the proportions are right. Fix the JSON and build again until it looks right.
5. Tell the user the paths of the `.tscn` and the `.mesh`, and in a sentence or two what the model is made of.

## Rules

- Only edit the JSON. The `.mesh` is overwritten on every build.
- The `.tscn` is created once and then kept, so the user's settings in it stay. Do not delete it to rebuild.
- When changing a model, add new materials at the end of `materials` and keep the order: the user may have replaced materials in Godot by their order.
- Exit code 3 means the model was built but the preview failed (for example, no GPU). The model files are fine; tell the user that there is no preview.
