"""Converts Poly Haven glTF models to USDZ.

blender -b --factory-startup --disable-autoexec -P convert.py -- <download dir> <output dir> <id>...
"""
import os
import shutil
import sys
import tempfile

import bpy
import numpy as np
from mathutils import Matrix

MAX_TRIANGLES = 40000
WALL = {"hanging_picture_frame_01", "hanging_picture_frame_02", "hanging_picture_frame_03", "fancy_picture_frame_01"}
LARGE_TEXTURES = {"modern_wooden_cabinet"}
# Source material name suffix -> name of the separate entity it becomes.
SPLIT = {"_artwork": "photo", "_canvas": "photo", "desk_lamp_arm_01_light": "bulb"}
RENAME = {"vintage_oil_lamp_flame": "bulb"}
JOIN = {"book_encyclopedia_set_01": "books"}
# Heavy parts that lose little when reduced, so that leaves keep their shape.
PART_BUDGETS = {
    "potted_plant_01_pebbles": 2000,
    "potted_plant_01_pot": 2500,
    "potted_plant_01_stem": 4000,
    "potted_plant_02_dirt": 5000,
}
# Turns applied around the vertical axis, in degrees, so that the model reads from the front.
TURN = {"desk_lamp_arm_01": -90}


def meshes():
    return [o for o in bpy.context.scene.objects if o.type == "MESH"]


def triangles(obj):
    obj.data.calc_loop_triangles()
    return len(obj.data.loop_triangles)


def select(objects):
    bpy.ops.object.select_all(action="DESELECT")
    for obj in objects:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]


def material_name(obj, polygon):
    return obj.material_slots[polygon.material_index].material.name


def split_by_material(obj):
    if len(obj.material_slots) < 2:
        return [obj]
    select([obj])
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.separate(type="MATERIAL")
    bpy.ops.object.mode_set(mode="OBJECT")
    return list(bpy.context.selected_objects)


def used_material(obj):
    return material_name(obj, obj.data.polygons[0])


def decimate(obj, ratio):
    select([obj])
    modifier = obj.modifiers.new("decimate", "DECIMATE")
    modifier.ratio = ratio
    modifier.use_collapse_triangulate = True
    bpy.ops.object.modifier_apply(modifier=modifier.name)


def limit_triangles():
    for obj in meshes():
        budget = PART_BUDGETS.get(obj.name)
        if budget and triangles(obj) > budget:
            decimate(obj, budget / triangles(obj))
    for _ in range(4):
        total = sum(map(triangles, meshes()))
        if total <= MAX_TRIANGLES:
            return
        largest = max(meshes(), key=triangles)
        rest = total - triangles(largest)
        if rest < MAX_TRIANGLES:
            decimate(largest, (MAX_TRIANGLES - rest) / triangles(largest) * 0.98)
        else:
            for obj in meshes():
                decimate(obj, MAX_TRIANGLES / total * 0.98)


def base_color_image(material):
    shader = next(n for n in material.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    return shader.inputs["Base Color"].links[0].from_node.image


def photo_material(pixels, width, height, work):
    image = bpy.data.images.new("photo_default", width, height, alpha=True)
    image.pixels.foreach_set(pixels.ravel())
    image.filepath_raw = os.path.join(work, "photo_default.png")
    image.file_format = "PNG"
    image.save()
    material = bpy.data.materials.new("photo")
    material.use_nodes = True  # Required before Blender 5.
    nodes = material.node_tree.nodes
    shader = next(n for n in nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Roughness"].default_value = 0.6
    texture = nodes.new("ShaderNodeTexImage")
    texture.image = image
    material.node_tree.links.new(texture.outputs["Color"], shader.inputs["Base Color"])
    return material


def prepare_photo(obj, model, work):
    """Gives the picture surface 0...1 upright UVs and crops the default picture to match."""
    mesh = obj.data
    layer = mesh.uv_layers.active.data
    loops = [i for p in mesh.polygons for i in p.loop_indices]
    points = [obj.matrix_world @ mesh.vertices[mesh.loops[i].vertex_index].co for i in loops]
    old = np.array([tuple(layer[i].uv) for i in loops])
    x = np.array([p.x for p in points])
    z = np.array([p.z for p in points])
    new = np.stack([(x - x.min()) / np.ptp(x), (z - z.min()) / np.ptp(z)], axis=1)
    if model == "hanging_picture_frame_01":
        # The source picture is an advertising placeholder.
        width, height = 512, 758
        pixels = np.tile(np.array([0.86, 0.80, 0.68, 1.0], dtype=np.float32), (height, width, 1))
    else:
        source = base_color_image(mesh.materials[mesh.polygons[0].material_index])
        sw, sh = source.size
        data = np.empty(sw * sh * 4, dtype=np.float32)
        source.pixels.foreach_get(data)
        data = data.reshape(sh, sw, 4)
        low, high = old.min(axis=0), old.max(axis=0)
        pixels = data[int(low[1] * sh):int(np.ceil(high[1] * sh)), int(low[0] * sw):int(np.ceil(high[0] * sw))].copy()
        height, width = pixels.shape[:2]
    for index, loop in enumerate(loops):
        layer[loop].uv = new[index]
    material = photo_material(pixels, width, height, work)
    mesh.materials.clear()
    mesh.materials.append(material)


def key_out_black(material, work):
    """The flame is painted on black: derive its opacity from brightness and make it glow."""
    image = base_color_image(material)
    width, height = image.size
    pixels = np.empty(width * height * 4, dtype=np.float32)
    image.pixels.foreach_get(pixels)
    pixels = pixels.reshape(height, width, 4)
    pixels[..., 3] = np.clip((pixels[..., :3].max(axis=2) - 0.08) * 3, 0, 1)
    flame = bpy.data.images.new("flame", width, height, alpha=True)
    flame.pixels.foreach_set(pixels.ravel())
    flame.filepath_raw = os.path.join(work, "flame.png")
    flame.file_format = "PNG"
    flame.save()
    tree = material.node_tree
    shader = next(n for n in tree.nodes if n.type == "BSDF_PRINCIPLED")
    texture = shader.inputs["Base Color"].links[0].from_node
    texture.image = flame
    for name in ("Alpha", "Emission Color"):
        for link in list(shader.inputs[name].links):
            tree.links.remove(link)
    tree.links.new(texture.outputs["Alpha"], shader.inputs["Alpha"])
    tree.links.new(texture.outputs["Color"], shader.inputs["Emission Color"])
    shader.inputs["Emission Strength"].default_value = 1


def place_origin(model):
    points = np.array([tuple(o.matrix_world @ v.co) for o in meshes() for v in o.data.vertices])
    low, high = points.min(axis=0), points.max(axis=0)
    if model in WALL:
        # Back face, centred. The front faces -Y here, which becomes +Z once exported.
        origin = ((low[0] + high[0]) / 2, high[1], (low[2] + high[2]) / 2)
    else:
        base = points[points[:, 2] <= low[2] + (high[2] - low[2]) * 0.04]
        centre = (base.min(axis=0) + base.max(axis=0)) / 2
        origin = (centre[0], centre[1], low[2])
    for obj in meshes():
        obj.data.transform(Matrix.Translation([-c for c in origin]))


def convert(source, output, model, work):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=os.path.join(source, model, model + ".gltf"))

    for obj in meshes():
        world = obj.matrix_world.copy()
        obj.parent = None
        obj.data.transform(world)
        obj.matrix_world = Matrix.Identity(4)
    for obj in [o for o in bpy.context.scene.objects if o.type != "MESH"]:
        bpy.data.objects.remove(obj)

    if model in JOIN:
        select(meshes())
        bpy.ops.object.join()
        bpy.context.active_object.name = JOIN[model]

    for obj in meshes():
        if obj.name == "vintage_oil_lamp_glass":
            # The chimney exports as an opaque tube; the lamp reads better without it.
            bpy.data.objects.remove(obj)

    for obj in meshes():
        if model in WALL or model == "desk_lamp_arm_01":
            original = obj.name
            for part in split_by_material(obj):
                name = used_material(part)
                entity = next((v for k, v in SPLIT.items() if name.endswith(k)), None)
                if name.endswith("_glass"):
                    # Glazing would veil the picture.
                    bpy.data.objects.remove(part)
                elif entity:
                    part.name = entity
                else:
                    part.name = original
        elif obj.name in RENAME:
            obj.name = RENAME[obj.name]

    for obj in meshes():
        if obj.name == "photo":
            prepare_photo(obj, model, work)
        elif obj.name == "bulb" and model == "vintage_oil_lamp":
            key_out_black(obj.material_slots[0].material, work)

    for obj in meshes():
        if model in TURN:
            obj.data.transform(Matrix.Rotation(np.radians(TURN[model]), 4, "Z"))

    limit_triangles()
    place_origin(model)
    for obj in meshes():
        obj.data.name = obj.name + "_mesh"

    path = os.path.join(output, model + ".usdz")
    bpy.ops.wm.usd_export(
        filepath=path,
        convert_orientation=True,
        export_global_up_selection="Y",
        export_global_forward_selection="NEGATIVE_Z",
        usdz_downscale_size="2048" if model in LARGE_TEXTURES else "1024",
        merge_parent_xform=True,
        export_animation=False,
        export_custom_properties=False,
        export_lights=False,
        export_cameras=False,
        convert_world_material=False,
    )
    print(f"RESULT {model} triangles={sum(map(triangles, meshes()))} bytes={os.path.getsize(path)}"
          f" entities={','.join(sorted(o.name for o in meshes()))}")


def main():
    source, output, *models = sys.argv[sys.argv.index("--") + 1:]
    output = os.path.abspath(output)
    os.makedirs(output, exist_ok=True)
    for model in models:
        work = tempfile.mkdtemp()
        try:
            convert(os.path.abspath(source), output, model, work)
        finally:
            shutil.rmtree(work)


main()
