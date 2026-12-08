#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
app_dir="$project_dir/dist/ScreensControl.app"
output_dir="$project_dir/dist/installers"
notarize=false
case "${1:-}" in
    '') ;;
    --notarize) notarize=true ;;
    *) echo 'Uso: bash scripts/package-installer.sh [--notarize]' >&2; exit 1 ;;
esac
if [ "$#" -gt 1 ]; then
    echo 'Uso: bash scripts/package-installer.sh [--notarize]' >&2
    exit 1
fi

for command_name in codesign ditto git hdiutil lipo python3 shasum; do
    command -v "$command_name" >/dev/null || { echo "Falta $command_name" >&2; exit 1; }
done
test -f "$project_dir/LICENSE" || { echo "Falta LICENSE en la raíz del proyecto" >&2; exit 1; }
test -f "$app_dir/Contents/MacOS/ScreensControl" || {
    echo "Primero ejecuta bash scripts/build-app.sh" >&2
    exit 1
}
codesign --verify --deep --strict "$app_dir"
signing_details="$(codesign -dv --verbose=4 "$app_dir" 2>&1)"
if [[ "$signing_details" != *runtime* ]]; then
    echo 'La app debe compilarse con Hardened Runtime antes de empaquetarla.' >&2
    exit 1
fi
if [ "$notarize" = true ]; then
    # Merely defining a profile never uploads anything: --notarize is required.
    # The profile must already exist in the user's Keychain. No credentials are
    # created, read into shell variables or embedded in the app/repository.
    test -n "${SCREENSCONTROL_NOTARY_PROFILE:-}" || {
        echo 'Define SCREENSCONTROL_NOTARY_PROFILE con un perfil notarytool existente en tu Llavero.' >&2
        exit 1
    }
    if [[ "${SCREENSCONTROL_SIGN_IDENTITY:-}" != "Developer ID Application: "* ]] ||
       [[ "$signing_details" != *"Authority=${SCREENSCONTROL_SIGN_IDENTITY}"* ]]; then
        echo 'La notarización requiere la identidad Developer ID Application de la app, indicada explícitamente.' >&2
        exit 1
    fi
    xcrun --find notarytool >/dev/null
    xcrun --find stapler >/dev/null
fi
architecture="$(lipo -archs "$app_dir/Contents/MacOS/ScreensControl")"
if [ "$architecture" != "arm64" ]; then
    echo "El instalador AppleSilicon requiere un ejecutable arm64, no $architecture." >&2
    exit 1
fi
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_dir/Contents/Info.plist")"
installer_name="ScreensControl-$version-AppleSilicon.dmg"
mkdir -p "$project_dir/.build" "$output_dir"
work_dir="$(mktemp -d "$project_dir/.build/installer-stage.XXXXXX")"
stage_dir="$work_dir/image"
mkdir "$stage_dir"
trap 'rm -rf "$work_dir"' EXIT

# Copy only the bundle: dist may contain local diagnostic logs and other builds.
ditto "$app_dir" "$stage_dir/ScreensControl.app"
ln -s /Applications "$stage_dir/Applications"
cp "$app_dir/Contents/Resources/THIRD_PARTY_NOTICES.md" "$stage_dir/THIRD_PARTY_NOTICES.md"
# Beside the app, not inside it: adding a resource would change the signed bundle.
cp "$project_dir/LICENSE" "$stage_dir/LICENSE"

if [ "$notarize" = true ]; then
    ditto -c -k --keepParent "$stage_dir/ScreensControl.app" "$work_dir/ScreensControl-notary.zip"
    xcrun notarytool submit "$work_dir/ScreensControl-notary.zip" \
        --keychain-profile "$SCREENSCONTROL_NOTARY_PROFILE" --wait --output-format json > "$work_dir/notary-app.json"
    python3 - "$work_dir/notary-app.json" <<'PY'
import json
import sys
from pathlib import Path
if json.loads(Path(sys.argv[1]).read_text()).get("status") != "Accepted":
    raise SystemExit("Apple no aceptó la notarización de la app; no se generará el instalador.")
PY
    xcrun stapler staple "$stage_dir/ScreensControl.app"
fi

# Record positive notarization evidence only after validating a stapled ticket.
# An unstapled Developer ID app may have been notarized online, but we do not
# claim that without evidence in the artifact being packaged.
app_ticket_validated=false
if [[ "$signing_details" == *"Authority=Developer ID Application: "* ]] &&
   xcrun stapler validate "$stage_dir/ScreensControl.app" > "$work_dir/stapler-app.txt" 2>&1; then
    app_ticket_validated=true
fi
if [ "$notarize" = true ] && [ "$app_ticket_validated" != true ]; then
    echo 'No se pudo validar el ticket de notarización de la app.' >&2
    exit 1
fi
codesign --verify --deep --strict "$stage_dir/ScreensControl.app"

python3 - "$project_dir" "$stage_dir/ScreensControl.app" "$stage_dir" "$output_dir" "$app_ticket_validated" <<'PY'
from pathlib import Path
import hashlib
import json
import plistlib
import re
import subprocess
import sys

project, app, stage, output = map(Path, sys.argv[1:5])
ticket_validated = sys.argv[5] == "true"
with (app / "Contents/Info.plist").open("rb") as handle:
    info = plistlib.load(handle)
details = subprocess.run(["codesign", "-dv", "--verbose=4", str(app)], check=True,
                         capture_output=True, text=True).stderr
authorities = re.findall(r"^Authority=(.+)$", details, re.MULTILINE)
team_match = re.search(r"^TeamIdentifier=(.+)$", details, re.MULTILINE)
team = team_match.group(1) if team_match and team_match.group(1) != "not set" else None
flags = re.search(r"\bflags=0x([0-9a-fA-F]+)", details)
hardened = bool(flags and int(flags.group(1), 16) & 0x10000)
signature = ("ad-hoc" if "Signature=adhoc" in details else
             "developer-id" if authorities and authorities[0].startswith("Developer ID Application: ") and team else None)
if signature is None or not hardened:
    raise SystemExit("Firma no admitida o Hardened Runtime ausente; revisa la compilación.")
metadata = {
    "app": "ScreensControl",
    "version": info["CFBundleShortVersionString"],
    "build": info["CFBundleVersion"],
    "architecture": "arm64",
    "minimum_macos": info["LSMinimumSystemVersion"],
    "signature": signature,
    "team_id": team,
    "hardened_runtime": hardened,
    "apple_notarized": ticket_validated,
    "notarization_evidence": "validated-stapled-ticket" if ticket_validated else "not-verified",
    "source_commit": subprocess.check_output(["git", "-C", str(project), "rev-parse", "HEAD"], text=True).strip(),
    "source_worktree_clean": not subprocess.check_output(["git", "-C", str(project), "status", "--porcelain"], text=True).strip(),
    "executable_sha256": hashlib.sha256((app / "Contents/MacOS/ScreensControl").read_bytes()).hexdigest(),
}
manifest = json.dumps(metadata, ensure_ascii=False, indent=2) + "\n"
(stage / "BUILD-INFO.json").write_text(manifest)
signature_notice = ("Esta app tiene firma ad hoc, sin Developer ID ni notarización de Apple.\n"
                    if signature == "ad-hoc" else
                    "Esta app tiene firma Developer ID Application y Team ID " + team + ".\n")
signature_notice += ("Se ha validado el ticket de notarización de Apple de esta app.\n"
                     if ticket_validated else "No se ha validado un ticket de notarización de Apple para esta app.\n")
(stage / "LEEME.txt").write_text("""ScreensControl: instalación sin compilar

Requiere un Mac con Apple Silicon (M1 o posterior), no Intel.
Mínimo declarado del ejecutable: macOS """ + metadata["minimum_macos"] + """.
Las pruebas realizadas y las pendientes están documentadas en GitHub.

1. Si ya utilizas otra copia, desactiva su inicio de sesión y usa Salir y restaurar.
2. Arrastra ScreensControl.app al acceso Applications de esta ventana.
3. Expulsa esta imagen de disco.
4. Abre ScreensControl desde Aplicaciones; aparecerá su icono en la barra superior.
5. Si quieres autoinicio, activa Abrir al iniciar sesión desde la copia instalada.

""" + signature_notice + """
macOS puede bloquear su primera apertura. Si confías en esta descarga de tu
repositorio, revisa Ajustes del Sistema > Privacidad y seguridad y la opción
de apertura individual que ofrezca macOS. No hace falta desactivar Gatekeeper.
Guía de Apple: https://support.apple.com/es-es/102445

Los permisos de Monitorización de entrada y el inicio de sesión son locales
de cada Mac; la imagen no los concede ni modifica automáticamente.
No actives el inicio de sesión desde la app dentro de la imagen de disco.

Repositorio y guía:
https://github.com/jdsacoto/ScreensControl
https://github.com/jdsacoto/ScreensControl/blob/main/docs/INSTALACION.md

BUILD-INFO.json identifica el ejecutable y el commit de las fuentes.
LICENSE contiene la licencia MIT de ScreensControl.
THIRD_PARTY_NOTICES.md conserva las atribuciones del transporte DDC.
""")
PY

hdiutil create -volname ScreensControl -srcfolder "$stage_dir" -format UDZO -ov "$work_dir/$installer_name"
if [ "$notarize" = true ]; then
    codesign --force --timestamp --sign "$SCREENSCONTROL_SIGN_IDENTITY" "$work_dir/$installer_name"
    codesign --verify --strict "$work_dir/$installer_name"
    xcrun notarytool submit "$work_dir/$installer_name" \
        --keychain-profile "$SCREENSCONTROL_NOTARY_PROFILE" --wait --output-format json > "$work_dir/notary-dmg.json"
    python3 - "$work_dir/notary-dmg.json" <<'PY'
import json
import sys
from pathlib import Path
if json.loads(Path(sys.argv[1]).read_text()).get("status") != "Accepted":
    raise SystemExit("Apple no aceptó la notarización del DMG; no se publicará como notarizado.")
PY
    xcrun stapler staple "$work_dir/$installer_name"
    xcrun stapler validate "$work_dir/$installer_name"
fi
hdiutil verify "$work_dir/$installer_name"
mv "$work_dir/$installer_name" "$output_dir/$installer_name"
cp "$stage_dir/BUILD-INFO.json" "$output_dir/BUILD-INFO.json"
(
    cd "$output_dir"
    shasum -a 256 "$installer_name" > SHA256SUMS.txt
)
printf '\nInstalador creado: %s\n' "$output_dir/$installer_name"
