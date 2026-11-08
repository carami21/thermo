#!/bin/bash
# Builds Thermo.app into ./build. No Xcode project needed — just the toolchain.
set -euo pipefail

cd "$(dirname "$0")"
APP="build/Thermo.app"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compiling…"
swiftc -O \
    -target arm64-apple-macosx13.0 \
    -framework AppKit -framework IOKit -framework ServiceManagement \
    -o "$APP/Contents/MacOS/Thermo" \
    Sources/*.swift

cp Info.plist "$APP/Contents/Info.plist"

# App icon. Regenerate from the source art with:
#   python3 icon/make-icon.py && iconutil -c icns AppIcon.iconset -o AppIcon.icns
if [ -f AppIcon.icns ]; then
    cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
else
    echo "warning: AppIcon.icns missing — building without an icon"
fi

# Ad-hoc signature keeps macOS from treating the bundle as damaged.
codesign --force --sign - "$APP" >/dev/null 2>&1 || \
    echo "warning: ad-hoc codesign failed (app will still run)"

echo "Built $APP"
