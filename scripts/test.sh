#!/bin/bash
# Usage: [SCRATCH=.build-x] scripts/test.sh [swift test arguments]
set -euo pipefail
cd "$(dirname "$0")/.."

F=/Library/Developer/CommandLineTools/Library/Developer
scratch=()
if [ -n "${SCRATCH:-}" ]; then scratch=(--scratch-path "$SCRATCH"); fi

exec swift test ${scratch[@]+"${scratch[@]}"} \
    -Xswiftc "-F$F/Frameworks" \
    -Xlinker "-F$F/Frameworks" \
    -Xlinker -rpath -Xlinker "$F/Frameworks" \
    -Xlinker -rpath -Xlinker "$F/usr/lib" \
    "$@"
