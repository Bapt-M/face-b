#!/bin/bash
# Builds MediaRemoteAdapter.framework from the vendored sources (arm64 and x86_64, ad hoc signed).
# The result is a flat directory: the perl script only loads <name>.framework/<name>.
# Run it again after changing the vendored sources, then commit the binary.
set -euo pipefail
cd "$(dirname "$0")/../Sources/NowPlaying/Resources"

source=mediaremote-adapter
framework=MediaRemoteAdapter.framework
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Local addition: the helper exits with the app, even after a crash or a kill.
cat > "$work/parent_watch.m" <<'OBJC'
#import <Foundation/Foundation.h>
#include <unistd.h>

__attribute__((constructor)) static void watchParent(void) {
    const char *value = getenv("FACEB_PARENT_PID");
    pid_t parent = value ? (pid_t)atoi(value) : 0;
    if (parent <= 1) return;
    static dispatch_source_t exitSource;
    exitSource = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)parent, DISPATCH_PROC_EXIT,
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_event_handler(exitSource, ^{ _exit(0); });
    dispatch_resume(exitSource);
    if (kill(parent, 0) != 0) _exit(0);
}
OBJC

sources=()
for file in env get globals keys now_playing repeat seek send shuffle speed stream commands test; do
    sources+=("$source/src/adapter/$file.m")
done
sources+=("$source/src/private/MediaRemote.m" "$source/src/utility/Debounce.m" "$source/src/utility/helpers.m")

rm -rf "$framework"
mkdir -p "$framework"
clang -dynamiclib -arch arm64 -arch x86_64 -mmacosx-version-min=15.0 -Os \
    -fobjc-arc -fvisibility=default -Wno-deprecated-declarations \
    -I "$source/include" -I "$source/src" \
    -framework Foundation -framework AppKit -framework UniformTypeIdentifiers -framework ImageIO \
    -install_name "@rpath/$framework/MediaRemoteAdapter" \
    -o "$framework/MediaRemoteAdapter" \
    "${sources[@]}" "$work/parent_watch.m"
strip -x "$framework/MediaRemoteAdapter"
codesign --force --sign - --identifier com.vandenbe.MediaRemoteAdapter "$framework/MediaRemoteAdapter"
echo "Built $PWD/$framework"
