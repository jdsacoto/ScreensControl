#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_dir"
export CLANG_MODULE_CACHE_PATH="$project_dir/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
mkdir -p "$CLANG_MODULE_CACHE_PATH"

# A local build never searches for or chooses a developer identity implicitly.
# Supply the full certificate name only when distributing with your own identity.
signing_identity="${SCREENSCONTROL_SIGN_IDENTITY:--}"
if [ "$signing_identity" != - ] && [[ "$signing_identity" != "Developer ID Application: "* ]]; then
    echo 'SCREENSCONTROL_SIGN_IDENTITY debe ser - o el nombre completo de tu certificado Developer ID Application.' >&2
    exit 1
fi

# Only this local package is compiled; it has no network dependencies.
package_options=(--disable-sandbox --build-system native --cache-path "$project_dir/.build/package-cache"
    --config-path "$project_dir/.build/config" --security-path "$project_dir/.build/security")
swift build -c release "${package_options[@]}"
binary_dir="$(swift build -c release --show-bin-path "${package_options[@]}")"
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
<key>CFBundleShortVersionString</key><string>0.8.3</string>
<key>CFBundleVersion</key><string>13</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSUIElement</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHumanReadableCopyright</key><string>ScreensControl · Uso personal</string>
</dict></plist>
PLIST
# The window and --diagnose show the version too; they must match Info.plist.
plist_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_dir/Contents/Info.plist")"
plist_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app_dir/Contents/Info.plist")"
if ! grep -qF "\"version\": \"$plist_version\", \"build\": $plist_build," "$project_dir/Sources/ScreensControl/main.swift" ||
   ! grep -qF "v$plist_version ($plist_build) · PERSONAL" "$project_dir/Sources/ScreensControl/ContentView.swift"; then
    echo "main.swift (--diagnose) y ContentView.swift deben indicar la versión $plist_version (build $plist_build) de Info.plist." >&2
    exit 1
fi
swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" scripts/make-icon.swift "$project_dir/.build/AppIcon.iconset"
cp "$project_dir/.build/AppIcon.icns" "$app_dir/Contents/Resources/AppIcon.icns"
# Keep all Hardened Runtime protections enabled: no exception entitlements,
# injection, unsigned libraries, JIT or debugger access are needed by this app.
if [ "$signing_identity" = - ]; then
    codesign --force --options runtime --timestamp=none --sign - "$app_dir"
else
    codesign --force --options runtime --timestamp --sign "$signing_identity" "$app_dir"
    signing_details="$(codesign -dv --verbose=4 "$app_dir" 2>&1)"
    if [[ "$signing_details" != *"Authority=Developer ID Application: "* ]] ||
       [[ "$signing_details" == *"TeamIdentifier=not set"* ]]; then
        echo 'La firma no corresponde a Developer ID Application con un Team ID válido.' >&2
        exit 1
    fi
fi
codesign --verify --deep --strict "$app_dir"
destination="$project_dir/dist/ScreensControl.app"
# Replace the bundle by rename, keeping the running process's executable inode.
if [ -d "$destination" ]; then mv "$destination" "$stage_dir/Previous.app"; fi
if ! mv "$app_dir" "$destination"; then
    if [ -d "$stage_dir/Previous.app" ]; then mv "$stage_dir/Previous.app" "$destination"; fi
    exit 1
fi
printf '\nApp creada: %s\n' "$destination"
