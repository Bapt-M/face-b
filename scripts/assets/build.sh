#!/bin/sh
# Downloads the sources and rebuilds Sources/RoomKit/Resources (catalog.json excepted).
# Usage: scripts/assets/build.sh [existing download directory]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out="$here/../../Sources/RoomKit/Resources"
dl=${1:-}
if [ -z "$dl" ]; then
    dl=$(mktemp -d "${TMPDIR:-/tmp}/faceb-assets.XXXXXX")
    python3 -I "$here/fetch.py" "$dl"
fi
blender=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}

for model in "$dl"/*/*.gltf; do
    basename "$model" .gltf
done | xargs -P 3 -I {} "$blender" -b --factory-startup --disable-autoexec \
    --python-exit-code 1 -P "$here/convert.py" -- "$dl" "$out" {}

mkdir -p "$out/textures"
for pair in wood_floor:floor painted_plaster_wall:wall walnut_veneer:walnut; do
    for map in diffuse normal roughness; do
        cp "$dl/${pair%:*}/${pair%:*}_$map.jpg" "$out/textures/${pair#*:}_$map.jpg"
    done
done
