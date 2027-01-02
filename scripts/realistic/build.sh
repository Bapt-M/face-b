#!/bin/bash
# Computes the bundled images of the realistic mode for a default room (needs Blender).
#   scripts/realistic/build.sh [room|desk]     living room: about 30 minutes, desk: about 8
# `BLENDER` overrides its path. A stopped run goes on from where it was: delete `.bake*` to start again.
set -euo pipefail
cd "$(dirname "$0")/../.."

case "${1:-room}" in
    room) images=.bake pack=realistic ;;
    desk) images=.bake-desk pack=realistic-desk ;;
    *) echo "Usage: $0 [room|desk]" >&2; exit 1 ;;
esac
blender="${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}"
mkdir -p "$images"
"$blender" -b --factory-startup --disable-autoexec --python-exit-code 1 \
    -P Sources/RoomKit/Resources/bake/bake.py -- "scripts/realistic/${1:-room}.json" | grep --line-buffered -E '^(CROP|PROGRESS|DONE)|Error'

tool="$(mktemp -d)/pack"
swiftc -O scripts/realistic/pack.swift -o "$tool"
rm -rf "Sources/RoomKit/Resources/$pack"
"$tool" "$images" "Sources/RoomKit/Resources/$pack"
rm -r "$(dirname "$tool")"
du -sh "Sources/RoomKit/Resources/$pack"
