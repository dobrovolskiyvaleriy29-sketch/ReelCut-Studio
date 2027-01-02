#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PYTHONDONTWRITEBYTECODE=1
[[ ! -L assets && -f assets/vosk/libvosk.dyld && -d assets/vosk-model-small-ru-0.22 ]] || { echo "Run bootstrap-public.sh in a clean public source tree." >&2; exit 2; }
P=/opt/homebrew/opt/python@3.13/bin/python3.13
mkdir -p build
root="$PWD/build/ReelCut-Studio.app"
[[ ! -e "$root" ]] || { echo "Existing build preserved; move it out of build/ before rebuilding." >&2; exit 2; }
app="$root/Contents"
res="$app/Resources"
mkdir -p "$app/MacOS" "$res/engine" "$res/assets"
sources=()
for f in src/*.swift; do
  case "$f" in src/Faces.swift|src/Mask.swift|src/HandPose.swift) ;; *) sources+=("$f");; esac
done
swiftc -D PUBLIC_RELEASE -target arm64-apple-macosx14.0 -framework AVKit -framework SwiftUI -framework AppKit -parse-as-library "${sources[@]}" -o "$app/MacOS/ReelCut"
swiftc -O src/Faces.swift -o "$res/assets/faces"
swiftc -O src/Mask.swift -o "$res/assets/mask"
swiftc -O src/HandPose.swift -o "$res/assets/handpose"
cp engine/*.py "$res/engine/"
# Proprietary-format CapCut template JSON files intentionally NOT copied.
for item in lib vosk vosk-model-small-ru-0.22; do
  cp -cR "assets/$item" "$res/assets/" || cp -R "assets/$item" "$res/assets/"
done
if [[ -f assets/turbo.bin ]]; then cp assets/turbo.bin "$res/assets/"; fi
find "$res/assets" -type f -name '*.pyc' -delete
cat > "$app/Info.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDisplayName</key><string>ReelCut Studio</string>
<key>CFBundleName</key><string>ReelCut Studio</string>
<key>CFBundleExecutable</key><string>ReelCut</string>
<key>CFBundleIconFile</key><string>ReelCut.icns</string>
<key>CFBundleIdentifier</key><string>org.reelcut.studio.preview</string>
<key>CFBundleShortVersionString</key><string>0.11.12</string>
<key>CFBundleVersion</key><string>29</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSDownloadsFolderUsageDescription</key><string>Read selected source videos.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Read selected editing media.</string>
</dict></plist>
PL
PYTHONPATH="$PWD/assets/lib" "$P" src/icon.py
iconutil --convert icns build/ReelCut.iconset -o "$res/ReelCut.icns"
codesign --force --deep --sign - "$root"
codesign --verify --deep --strict "$root"
echo "Local self-built app: $root"
