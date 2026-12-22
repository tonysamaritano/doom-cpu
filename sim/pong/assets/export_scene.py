"""Regenerate runtime geometry from the packed scene: blender -b monitor.blend -P export_scene.py"""

import struct
from pathlib import Path
import bpy

scene = bpy.context.scene
deps = bpy.context.evaluated_depsgraph_get()
out = Path(bpy.data.filepath).parent
camera = scene.camera
projection = camera.calc_matrix_camera(deps, x=1536, y=1024)
transform = projection @ camera.matrix_world.inverted()
# Stable material IDs shared with CRT.metal.
materials = [
    "Warm ivory",
    "Graphite",
    "Shadow brown",
    "Almost black",
    "Deep graphite",
    "Aged champagne",
    "Warm ivory screen printing",
    "CRT",
    "Walnut veneer",
    "Warm putty",
]
vertices, indices, lookup = [], [], {}
for source in scene.objects:
    if source.type not in {"MESH", "CURVE"} or not source.visible_camera:
        continue
    obj = source.evaluated_get(deps)
    mesh = obj.to_mesh()
    mesh.calc_loop_triangles()
    normal_transform = obj.matrix_world.to_3x3().inverted().transposed()
    uv = mesh.uv_layers.active
    for tri in mesh.loop_triangles:
        material = mesh.materials[tri.material_index].name
        kind = next(i for i in reversed(range(len(materials))) if material.startswith(materials[i]))
        for idx in tri.loops:
            pos = obj.matrix_world @ mesh.vertices[mesh.loops[idx].vertex_index].co
            normal = (normal_transform @ mesh.corner_normals[idx].vector).normalized()
            coords = uv.data[idx].uv if uv else (0, 0)
            item = struct.pack("<8fI", *pos, *normal, *coords, kind)
            if item not in lookup:
                lookup[item] = len(vertices)
                vertices.append(item)
            indices.append(lookup[item])
    obj.to_mesh_clear()
with (out / "studio.mesh").open("wb") as f:
    f.write(struct.pack("<16f", *(transform[r][c] for c in range(4) for r in range(4))))
    f.write(struct.pack("<4fII", *camera.matrix_world.translation, 1, len(vertices), len(indices)))
    f.write(b"".join(vertices))
    f.write(struct.pack(f"<{len(indices)}I", *indices))
for texture in ("veneer", "ivory", "charcoal", "plaster", "walnut"):
    name = texture + ".png"
    (out / name).write_bytes(bpy.data.images[name].packed_file.data)
