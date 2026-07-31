from __future__ import annotations

import json
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ERRORS: list[str] = []


def fail(message: str) -> None:
    ERRORS.append(message)


def png_info(path: Path) -> tuple[int, int, int]:
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("assinatura PNG inválida")
    if data[12:16] != b"IHDR":
        raise ValueError("IHDR ausente")
    width, height, _, color_type = struct.unpack(">IIBB", data[16:26])
    return width, height, color_type


def check_png(relative: str, expected: int, opaque: bool = True) -> None:
    path = ROOT / relative
    if not path.is_file():
        fail(f"Arquivo ausente: {relative}")
        return
    try:
        width, height, color_type = png_info(path)
    except Exception as exc:
        fail(f"PNG inválido {relative}: {exc}")
        return
    if (width, height) != (expected, expected):
        fail(f"Dimensão incorreta em {relative}: {width}x{height}, esperado {expected}x{expected}")
    if opaque and color_type in (4, 6):
        fail(f"PNG possui canal alpha: {relative}")


android = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}
for app in ("client_app", "driver_app"):
    for folder, size in android.items():
        check_png(f"apps/{app}/android/app/src/main/res/{folder}/ic_launcher.png", size)
        check_png(f"apps/{app}/android/app/src/main/res/{folder}/ic_launcher_round.png", size)
    manifest = (ROOT / f"apps/{app}/android/app/src/main/AndroidManifest.xml").read_text(encoding="utf-8")
    if 'android:roundIcon="@mipmap/ic_launcher_round"' not in manifest:
        fail(f"roundIcon não configurado no AndroidManifest de {app}")


ios_sizes = {
    "Icon-App-20x20@1x.png": 20,
    "Icon-App-20x20@2x.png": 40,
    "Icon-App-20x20@3x.png": 60,
    "Icon-App-29x29@1x.png": 29,
    "Icon-App-29x29@2x.png": 58,
    "Icon-App-29x29@3x.png": 87,
    "Icon-App-40x40@1x.png": 40,
    "Icon-App-40x40@2x.png": 80,
    "Icon-App-40x40@3x.png": 120,
    "Icon-App-60x60@2x.png": 120,
    "Icon-App-60x60@3x.png": 180,
    "Icon-App-76x76@1x.png": 76,
    "Icon-App-76x76@2x.png": 152,
    "Icon-App-83.5x83.5@2x.png": 167,
    "Icon-App-1024x1024@1x.png": 1024,
}
for app in ("client_app", "driver_app"):
    base = f"apps/{app}/ios/Runner/Assets.xcassets/AppIcon.appiconset"
    for filename, size in ios_sizes.items():
        check_png(f"{base}/{filename}", size)

for filename, size in {
    "favicon-16x16.png": 16,
    "favicon-32x32.png": 32,
    "apple-touch-icon.png": 180,
    "admin-icon-192.png": 192,
    "admin-icon-512.png": 512,
    "riderx-admin-icon.png": 1024,
}.items():
    check_png(f"apps/admin_panel/public/{filename}", size)

ico = ROOT / "apps/admin_panel/public/favicon.ico"
if not ico.is_file() or ico.stat().st_size < 100:
    fail("favicon.ico ausente ou vazio")

index = (ROOT / "apps/admin_panel/index.html").read_text(encoding="utf-8")
for marker in ("/favicon.ico", "/favicon-32x32.png", "/apple-touch-icon.png", "/site.webmanifest"):
    if marker not in index:
        fail(f"Referência ausente no index.html: {marker}")

try:
    manifest = json.loads((ROOT / "apps/admin_panel/public/site.webmanifest").read_text(encoding="utf-8"))
    if manifest.get("name") != "RiderX Admin":
        fail("site.webmanifest não identifica RiderX Admin")
except Exception as exc:
    fail(f"site.webmanifest inválido: {exc}")

for relative in (
    "docs/branding/riderx-client-app-icon.png",
    "docs/branding/riderx-driver-app-icon.png",
    "docs/branding/riderx-admin-app-icon.png",
):
    check_png(relative, 1024)

client_pubspec = (ROOT / "apps/client_app/pubspec.yaml").read_text(encoding="utf-8")
driver_pubspec = (ROOT / "apps/driver_app/pubspec.yaml").read_text(encoding="utf-8")
admin_package = json.loads((ROOT / "apps/admin_panel/package.json").read_text(encoding="utf-8"))
if "version: 1.0.30+45" not in client_pubspec:
    fail("Versão do Cliente não atualizada")
if "version: 1.0.34+50" not in driver_pubspec:
    fail("Versão do Motorista não atualizada")
if admin_package.get("version") != "1.0.2":
    fail("Versão do Admin não atualizada")

if ERRORS:
    print("Validação do Hotfix 10.40.21 falhou:")
    for error in ERRORS:
        print(f"- {error}")
    sys.exit(1)

print("Hotfix 10.40.21 validado: Android, iOS e favicon Admin estão consistentes.")
