#!/bin/bash
# Computes the bundled images of the realistic mode for the default room (needs Blender, about 30 minutes).
# `BLENDER` overrides its path. A stopped run goes on from where it was: delete `.bake` to start again.
set -euo pipefail
cd "$(dirname "$0")/../.."

blender="${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}"
mkdir -p .bake
"$blender" -b --factory-startup --disable-autoexec --python-exit-code 1 \
    -P Sources/RoomKit/Resources/bake/bake.py -- scripts/realistic/room.json | grep --line-buffered -E '^(CROP|PROGRESS|DONE)|Error'

tool="$(mktemp -d)/pack"
swiftc -O scripts/realistic/pack.swift -o "$tool"
rm -rf Sources/RoomKit/Resources/realistic
"$tool" .bake Sources/RoomKit/Resources/realistic
rm -r "$(dirname "$tool")"
du -sh Sources/RoomKit/Resources/realistic
