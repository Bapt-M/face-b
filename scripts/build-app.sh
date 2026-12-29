#!/bin/bash
# Builds "build/Face B.app" (release, ad hoc signed). Honours SCRATCH like test.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

scratch=()
if [ -n "${SCRATCH:-}" ]; then scratch=(--scratch-path "$SCRATCH"); fi

swift build -c release ${scratch[@]+"${scratch[@]}"}
bin="$(swift build -c release ${scratch[@]+"${scratch[@]}"} --show-bin-path)"

app="build/Face B.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/FaceBApp" "$app/Contents/MacOS/FaceBApp"
for bundle in "$bin"/FaceB_*.bundle; do
    cp -R "$bundle" "$app/Contents/Resources/"
done

cp LICENSE THIRD_PARTY.md "$app/Contents/Resources/"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>fr</string>
    <key>CFBundleDisplayName</key>
    <string>Face B</string>
    <key>CFBundleExecutable</key>
    <string>FaceBApp</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.faceb.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Face B</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
PLIST

# Strips local symbols, which record absolute build paths.
strip -x "$app/Contents/MacOS/FaceBApp"
xattr -cr "$app"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built $app"
