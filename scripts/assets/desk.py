"""Models the objects of the desk room: desk, glass lamp and backlit frame.

blender -b --factory-startup --disable-autoexec --python-exit-code 1 -P desk.py -- <resources dir>

Z is up and the front looks towards -Y. Names matter: `bulb` and `glow` give light, `glass` is clear, `photo` is a picture.
"""
import math
import os
import sys
import tempfile

import bpy
import numpy as np

OUTPUT = os.path.abspath(sys.argv[sys.argv.index("--") + 1])
VENEER = os.path.join(OUTPUT, "bake/textures/walnut_veneer_")
WORK = tempfile.mkdtemp()


def image(suffix, tint=(1, 1, 1), contrast=1.0, size=2048):
    source = bpy.data.images.load(VENEER + suffix + ".jpg")
    if source.size[0] > size:
        source.scale(size, size)
    pixels = np.empty(source.size[0] * source.size[1] * 4, np.float32)
    source.pixels.foreach_get(pixels)
    pixels = pixels.reshape(-1, 4)
    mean = pixels[:, :3].mean(0)
    pixels[:, :3] = np.clip(((pixels[:, :3] - mean) * contrast + mean) * tint, 0, 1)
    result = bpy.data.images.new(suffix, *source.size)
    result.pixels.foreach_set(pixels.ravel())
    result.filepath_raw = os.path.join(WORK, f"{suffix}_{len(bpy.data.images)}.jpg")
    result.file_format = "JPEG"
    result.save()
    return bpy.data.images.load(result.filepath_raw)


def material(name, color, roughness, metallic=0.0, alpha=1.0, emission=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    shader = m.node_tree.nodes["Principled BSDF"]
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Roughness"].default_value = roughness
    shader.inputs["Metallic"].default_value = metallic
    shader.inputs["Alpha"].default_value = alpha
    if emission:
        shader.inputs["Emission Color"].default_value = (1, 0.62, 0.3, 1)
        shader.inputs["Emission Strength"].default_value = emission
    return m


def walnut(name, tint, roughness_scale=1.0):
    m = material(name, (1, 1, 1), 0.4)
    tree = m.node_tree
    shader = tree.nodes["Principled BSDF"]

    def texture(picture, data):
        node = tree.nodes.new("ShaderNodeTexImage")
        node.image = picture
        if data:
            picture.colorspace_settings.name = "Non-Color"
        return node.outputs["Color"]

    tree.links.new(texture(image("Diffuse", tint, 1.3), False), shader.inputs["Base Color"])
    tree.links.new(texture(image("Rough", (roughness_scale,) * 3, size=1024), True), shader.inputs["Roughness"])
    bumps = tree.nodes.new("ShaderNodeNormalMap")
    tree.links.new(texture(image("nor_gl", size=1024), True), bumps.inputs["Color"])
    tree.links.new(bumps.outputs["Normal"], shader.inputs["Normal"])
    return m


def mesh(name, vertices, faces, m, smooth=False, uvs=None):
    data = bpy.data.meshes.new(name)
    data.from_pydata(vertices, [], faces)
    data.update()
    obj = bpy.data.objects.new(name, data)
    bpy.context.scene.collection.objects.link(obj)
    data.materials.append(m)
    for polygon in data.polygons:
        polygon.use_smooth = smooth
    if uvs:
        layer = data.uv_layers.new(name="UVMap")
        for loop in data.loops:
            layer.data[loop.index].uv = uvs[loop.vertex_index]
    return obj


def box(name, low, high, m, bevel=0.0, grain=0, tile=1.0, offset=(0.0, 0.0), taper=1.0):
    """`grain` is the axis that the wood follows. `taper` narrows the lower end."""
    (x0, y0, z0), (x1, y1, z1) = low, high
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    vertices = [
        (cx + (x - cx) * k, cy + (y - cy) * k, z)
        for z, k in ((z0, taper), (z1, 1)) for x, y in ((x0, y0), (x1, y0), (x1, y1), (x0, y1))]
    faces = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    obj = mesh(name, vertices, faces, m)
    if bevel:
        modifier = obj.modifiers.new("bevel", "BEVEL")
        modifier.width, modifier.segments = bevel, 3
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.modifier_apply(modifier="bevel")
    layer = obj.data.uv_layers.new(name="UVMap")
    for polygon in obj.data.polygons:
        normal = [abs(v) for v in polygon.normal]
        across = [axis for axis in range(3) if axis != grain and axis != normal.index(max(normal))]
        side = across[0]
        for i in polygon.loop_indices:
            p = obj.data.vertices[obj.data.loops[i].vertex_index].co
            # The grain of the texture runs along V.
            layer.data[i].uv = (p[side] / tile + offset[0], p[grain] / tile + offset[1])
    return obj


def lathe(name, profile, m, segments=96, flutes=0, depth=0.0):
    vertices, faces = [], []
    for r, z in profile:
        for s in range(segments):
            angle = 2 * math.pi * s / segments
            k = r * (1 - depth * (0.5 - 0.5 * math.cos(flutes * angle))) if flutes else r
            vertices.append((k * math.cos(angle), k * math.sin(angle), z))
    for ring in range(len(profile) - 1):
        for s in range(segments):
            a, b = ring * segments + s, ring * segments + (s + 1) % segments
            faces.append((a, b, b + segments, a + segments))
    return mesh(name, vertices, faces, m, smooth=True)


def curve(points, count=12):
    """Smooth profile through the points."""
    result = []
    for i in range(len(points) - 1):
        p = [np.array(points[min(max(k, 0), len(points) - 1)], float) for k in (i - 1, i, i + 1, i + 2)]
        for t in np.linspace(0, 1, count, endpoint=False):
            result.append(tuple(0.5 * (
                2 * p[1] + (p[2] - p[0]) * t + (2 * p[0] - 5 * p[1] + 4 * p[2] - p[3]) * t**2
                + (3 * p[1] - p[0] - 3 * p[2] + p[3]) * t**3)))
    return result + [tuple(points[-1])]


def tube(name, points, radius, m, sides=10):
    path = [np.array(p) for p in curve(points, 10)]
    vertices, faces = [], []
    for i, p in enumerate(path):
        along = path[min(i + 1, len(path) - 1)] - path[max(i - 1, 0)]
        along /= np.linalg.norm(along)
        side = np.cross(along, (0, 0, 1))
        side /= np.linalg.norm(side)
        up = np.cross(side, along)
        for s in range(sides):
            a = 2 * math.pi * s / sides
            vertices.append(tuple(p + radius * (math.cos(a) * side + math.sin(a) * up)))
    for i in range(len(path) - 1):
        for s in range(sides):
            a, b = i * sides + s, i * sides + (s + 1) % sides
            faces.append((a, b, b + sides, a + sides))
    return mesh(name, vertices, faces, m, smooth=True)


def join(name, objects):
    bpy.ops.object.select_all(action="DESELECT")
    for obj in objects:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    bpy.ops.object.join()
    objects[0].name = name


def walnut_desk():
    wood = walnut("desk_walnut", (0.66, 0.43, 0.33))
    width, depth, height, top = 2.4, 0.95, 0.74, 0.036
    x, back, front = width / 2, 0.0, -depth
    parts = [box("top", (-x, front, height - top), (x, back, height), wood, 0.004, tile=1.15, offset=(0.1, 0.3))]
    for side in (-1, 1):
        for y in (front + 0.07, back - 0.07):
            cx = side * (x - 0.10)
            parts.append(box(
                "leg", (cx - 0.03, y - 0.03, 0), (cx + 0.03, y + 0.03, height - top), wood, 0.004, grain=2, taper=0.6))
    under = height - top
    for y in (front + 0.07, back - 0.07):
        parts.append(box("apron", (-x + 0.13, y - 0.011, under - 0.09), (x - 0.13, y + 0.011, under), wood, 0.002))
    for side in (-1, 1):
        cx = side * (x - 0.10)
        parts.append(box(
            "apron", (cx - 0.011, front + 0.1, under - 0.09), (cx + 0.011, back - 0.1, under), wood, 0.002, grain=1))
    join("desk", parts)


def glass_lamp():
    bronze = material("lamp_bronze", (0.20, 0.115, 0.06), 0.34, 1)
    lathe("body", [(0.0, 0.0), (0.060, 0.0)] + curve(
        [(0.061, 0.002), (0.060, 0.007), (0.050, 0.022), (0.036, 0.045), (0.029, 0.066), (0.030, 0.074)]) + [
        (0.050, 0.076), (0.0515, 0.078), (0.0515, 0.086), (0.050, 0.088), (0.019, 0.088), (0.018, 0.090),
        (0.018, 0.168), (0.016, 0.170), (0.0, 0.170)], bronze)
    glass = material("lamp_glass", (1, 1, 1), 0.04, 0, 0.16)
    lathe("glass", curve(
        [(0.0475, 0.086), (0.066, 0.091), (0.080, 0.106), (0.085, 0.140), (0.0855, 0.205), (0.080, 0.254),
         (0.062, 0.294), (0.034, 0.317), (0.002, 0.324)], 10), glass, 32 * 10, 32, 0.07)
    lathe("bulb", [(0.0, 0.170), (0.016, 0.170)] + curve(
        [(0.019, 0.173), (0.022, 0.184), (0.023, 0.215), (0.021, 0.236), (0.012, 0.249), (0.0, 0.252)], 8),
        material("lamp_bulb", (1, 0.9, 0.75), 0.5, emission=1), 48)
    tube("cable", [(0.05, 0.02, 0.004), (0.09, 0.03, 0.003), (0.17, 0.01, 0.003), (0.27, 0.05, 0.003),
                   (0.40, 0.09, 0.003), (0.62, 0.07, 0.003)], 0.0026, material("lamp_cable", (0.02, 0.017, 0.015), 0.5))


def backlit_frame():
    wood = walnut("frame_walnut", (0.58, 0.44, 0.36))
    w, h, edge, back, front = 0.235, 0.31, 0.026, -0.034, -0.066
    bars = []
    for sign in (-1, 1):
        bars.append(box("bar", (min(sign * w, sign * (w - edge)), front, 0), (max(sign * w, sign * (w - edge)), back, 2 * h),
                        wood, 0.0015, grain=2, tile=0.7, offset=(0.2 * sign, 0)))
        z = h + sign * (h - edge / 2)
        bars.append(box("bar", (-w + edge, front, z - edge / 2), (w - edge, back, z + edge / 2),
                        wood, 0.0015, tile=0.7, offset=(0.37, 0.2 * sign)))
    join("frame", bars)
    x, z0, z1 = w - edge, edge, 2 * h - edge
    px, pz0, pz1 = 0.135, 0.11, 2 * h - 0.10
    y, cut = front + 0.014, front + 0.0165
    ring = [(-x, y, z0), (x, y, z0), (x, y, z1), (-x, y, z1), (-px, y, pz0), (px, y, pz0), (px, y, pz1), (-px, y, pz1)]
    ring += [(vx, cut, vz) for vx, _, vz in ring[4:]]
    faces = [(i, (i + 1) % 4, 4 + (i + 1) % 4, 4 + i) for i in range(4)]
    faces += [(4 + i, 4 + (i + 1) % 4, 8 + (i + 1) % 4, 8 + i) for i in range(4)]
    mesh("mat", ring, faces, material("frame_mat", (0.72, 0.66, 0.54), 0.9))
    mesh("photo", [(-px, cut, pz0), (px, cut, pz0), (px, cut, pz1), (-px, cut, pz1)], [(0, 1, 2, 3)],
         material("frame_photo", (0.5, 0.5, 0.5), 0.6), uvs=[(0, 0), (1, 0), (1, 1), (0, 1)])
    box("back", (-x, back - 0.003, z0), (x, back, z1), material("frame_back", (0.03, 0.025, 0.02), 0.8))
    k = 0.018
    mesh("glow", [(-w + k, back + 0.003, k), (-w + k, back + 0.003, 2 * h - k), (w - k, back + 0.003, 2 * h - k),
                  (w - k, back + 0.003, k)], [(3, 2, 1, 0)], material("frame_glow", (1, 0.7, 0.4), 0.5, emission=1))


for build in (walnut_desk, glass_lamp, backlit_frame):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    build()
    name = build.__name__
    for obj in bpy.context.scene.objects:
        obj.data.name = obj.name + "_mesh"
    path = os.path.join(OUTPUT, name + ".usdz")
    bpy.ops.wm.usd_export(
        filepath=path, convert_orientation=True, export_global_up_selection="Y",
        export_global_forward_selection="NEGATIVE_Z", usdz_downscale_size="2048", merge_parent_xform=True,
        export_animation=False, export_custom_properties=False, export_lights=False, export_cameras=False,
        convert_world_material=False)
    print("RESULT", name, os.path.getsize(path), ",".join(sorted(o.name for o in bpy.context.scene.objects)))
