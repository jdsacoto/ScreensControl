#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_dir"
export CLANG_MODULE_CACHE_PATH="$project_dir/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
mkdir -p "$CLANG_MODULE_CACHE_PATH"

# Only this local package is compiled; it has no network dependencies.
swift build -c release --disable-sandbox --build-system native --cache-path "$project_dir/.build/package-cache"
binary_dir="$(swift build -c release --show-bin-path --disable-sandbox --build-system native --cache-path "$project_dir/.build/package-cache")"
mkdir -p "$project_dir/dist"
stage_dir="$(mktemp -d "$project_dir/.build/app-package.XXXXXX")"
app_dir="$stage_dir/ScreensControl.app"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp "$binary_dir/ScreensControl" "$app_dir/Contents/MacOS/ScreensControl"
cp "$project_dir/docs/THIRD_PARTY_NOTICES.md" "$app_dir/Contents/Resources/THIRD_PARTY_NOTICES.md"
cat > "$app_dir/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ScreensControl</string>
<key>CFBundleIdentifier</key><string>app.screenscontrol.personal</string>
<key>CFBundleName</key><string>ScreensControl</string>
<key>CFBundleDisplayName</key><string>ScreensControl</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.6.0</string>
<key>CFBundleVersion</key><string>7</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSUIElement</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHumanReadableCopyright</key><string>ScreensControl · Uso personal</string>
</dict></plist>
PLIST
swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" scripts/make-icon.swift "$project_dir/.build/AppIcon.iconset"
cp "$project_dir/.build/AppIcon.icns" "$app_dir/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app_dir"
codesign --verify --deep --strict "$app_dir"
destination="$project_dir/dist/ScreensControl.app"
# Replace the bundle by rename, keeping the running process's executable inode.
if [ -d "$destination" ]; then mv "$destination" "$stage_dir/Previous.app"; fi
if ! mv "$app_dir" "$destination"; then
    if [ -d "$stage_dir/Previous.app" ]; then mv "$stage_dir/Previous.app" "$destination"; fi
    exit 1
fi
printf '\nApp creada: %s\n' "$destination"
