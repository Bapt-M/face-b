"""Downloads the Poly Haven sources into an empty directory: python3 -I fetch.py <directory>."""
import hashlib
import json
import os
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor

MODELS = """
modern_wooden_cabinet mid_century_lounge_chair side_table_01
hanging_picture_frame_01 hanging_picture_frame_02 hanging_picture_frame_03 fancy_picture_frame_01
desk_lamp_arm_01 vintage_oil_lamp potted_plant_01 potted_plant_02 potted_plant_04
marble_bust_01 horse_statue_01 carved_wooden_elephant ceramic_vase_01 brass_vase_01
book_encyclopedia_set_01
""".split()
TEXTURES = ["wood_floor", "painted_plaster_wall", "walnut_veneer"]
MAPS = {"diffuse": "Diffuse", "normal": "nor_gl", "roughness": "Rough"}


def get(url):
    if not url.startswith(("https://dl.polyhaven.org/", "https://api.polyhaven.com/")):
        raise ValueError("unexpected host: " + url)
    request = urllib.request.Request(url, headers={"User-Agent": "faceb-assets/1.0"})
    with urllib.request.urlopen(request, timeout=120) as response:
        return response.read()


def save(job):
    base, relative, entry = job
    path = os.path.normpath(os.path.join(base, relative))
    if not path.startswith(base + os.sep):
        raise ValueError("path escapes the download directory: " + relative)
    data = get(entry["url"])
    if hashlib.md5(data).hexdigest() != entry["md5"]:
        raise ValueError("checksum mismatch: " + relative)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as file:
        file.write(data)


def main():
    root = os.path.abspath(sys.argv[1])
    jobs = []
    for asset in MODELS + TEXTURES:
        files = json.loads(get("https://api.polyhaven.com/files/" + asset))
        base = os.path.join(root, asset)
        if asset in MODELS:
            resolution = "2k" if asset == "modern_wooden_cabinet" else "1k"
            gltf = files["gltf"][resolution]["gltf"]
            jobs.append((base, asset + ".gltf", gltf))
            jobs += [(base, name, entry) for name, entry in gltf["include"].items()]
        else:
            jobs += [(base, f"{asset}_{suffix}.jpg", files[key]["2k"]["jpg"]) for suffix, key in MAPS.items()]
    with ThreadPoolExecutor(8) as pool:
        list(pool.map(save, jobs))


main()
