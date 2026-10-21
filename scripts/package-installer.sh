#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
app_dir="$project_dir/dist/ScreensControl.app"
output_dir="$project_dir/dist/installers"

for command_name in codesign ditto git hdiutil lipo python3 shasum; do
    command -v "$command_name" >/dev/null || { echo "Falta $command_name" >&2; exit 1; }
done
test -f "$app_dir/Contents/MacOS/ScreensControl" || {
    echo "Primero ejecuta bash scripts/build-app.sh" >&2
    exit 1
}
codesign --verify --deep --strict "$app_dir"
if ! codesign -dv "$app_dir" 2>&1 | /usr/bin/grep -x 'Signature=adhoc' >/dev/null; then
    echo "Este paquete documenta una firma ad hoc; revisa la firma antes de distribuir." >&2
    exit 1
fi
architecture="$(lipo -archs "$app_dir/Contents/MacOS/ScreensControl")"
if [ "$architecture" != "arm64" ]; then
    echo "El instalador AppleSilicon requiere un ejecutable arm64, no $architecture." >&2
    exit 1
fi
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_dir/Contents/Info.plist")"
installer_name="ScreensControl-$version-AppleSilicon.dmg"
mkdir -p "$project_dir/.build" "$output_dir"
stage_dir="$(mktemp -d "$project_dir/.build/installer-stage.XXXXXX")"
trap 'rm -rf "$stage_dir"' EXIT

# Copy only the bundle: dist may contain local diagnostic logs and other builds.
ditto "$app_dir" "$stage_dir/ScreensControl.app"
ln -s /Applications "$stage_dir/Applications"
cp "$app_dir/Contents/Resources/THIRD_PARTY_NOTICES.md" "$stage_dir/THIRD_PARTY_NOTICES.md"

python3 - "$project_dir" "$app_dir" "$stage_dir" "$output_dir" <<'PY'
from pathlib import Path
import hashlib
import json
import plistlib
import subprocess
import sys

project, app, stage, output = map(Path, sys.argv[1:])
with (app / "Contents/Info.plist").open("rb") as handle:
    info = plistlib.load(handle)
metadata = {
    "app": "ScreensControl",
    "version": info["CFBundleShortVersionString"],
    "build": info["CFBundleVersion"],
    "architecture": "arm64",
    "minimum_macos": info["LSMinimumSystemVersion"],
    "signature": "ad-hoc",
    "apple_notarized": False,
    "source_commit": subprocess.check_output(["git", "-C", str(project), "rev-parse", "HEAD"], text=True).strip(),
    "source_worktree_clean": not subprocess.check_output(["git", "-C", str(project), "status", "--porcelain"], text=True).strip(),
    "executable_sha256": hashlib.sha256((app / "Contents/MacOS/ScreensControl").read_bytes()).hexdigest(),
}
manifest = json.dumps(metadata, ensure_ascii=False, indent=2) + "\n"
(stage / "BUILD-INFO.json").write_text(manifest)
(output / "BUILD-INFO.json").write_text(manifest)
(stage / "LEEME.txt").write_text("""ScreensControl: instalación sin compilar

Requiere un Mac con Apple Silicon (M1 o posterior), no Intel.
Mínimo declarado del ejecutable: macOS """ + metadata["minimum_macos"] + """.
Las pruebas realizadas y las pendientes están documentadas en GitHub.

1. Si ya utilizas otra copia, desactiva su inicio de sesión y usa Salir y restaurar.
2. Arrastra ScreensControl.app al acceso Applications de esta ventana.
3. Expulsa esta imagen de disco.
4. Abre ScreensControl desde Aplicaciones; aparecerá su icono en la barra superior.
5. Si quieres autoinicio, activa Abrir al iniciar sesión desde la copia instalada.

Esta app tiene firma ad hoc, sin Developer ID ni notarización de Apple.
macOS puede bloquear su primera apertura. Si confías en esta descarga de tu
repositorio, revisa Ajustes del Sistema > Privacidad y seguridad y la opción
de apertura individual que ofrezca macOS. No hace falta desactivar Gatekeeper.
Guía de Apple: https://support.apple.com/es-es/102445

Los permisos de Monitorización de entrada y el inicio de sesión son locales
de cada Mac; la imagen no los concede ni modifica automáticamente.
No actives el inicio de sesión desde la app dentro de la imagen de disco.

Repositorio privado y guía:
https://github.com/jdsacoto/ScreensControl
https://github.com/jdsacoto/ScreensControl/blob/main/docs/INSTALACION.md

BUILD-INFO.json identifica el ejecutable y el commit de las fuentes.
THIRD_PARTY_NOTICES.md conserva las atribuciones del transporte DDC.
""")
PY

hdiutil create -volname ScreensControl -srcfolder "$stage_dir" -format UDZO -ov "$output_dir/$installer_name"
hdiutil verify "$output_dir/$installer_name"
(
    cd "$output_dir"
    shasum -a 256 "$installer_name" > SHA256SUMS.txt
)
printf '\nInstalador creado: %s\n' "$output_dir/$installer_name"
