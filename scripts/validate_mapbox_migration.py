#!/usr/bin/env python3
from __future__ import annotations

import json
import os
import plistlib
import re
import subprocess
import sys
from pathlib import Path
from xml.etree import ElementTree

import yaml

ROOT = Path(__file__).resolve().parents[1]
ERRORS: list[str] = []
WARNINGS: list[str] = []
CHECKS: list[str] = []


def ok(message: str) -> None:
    CHECKS.append(message)


def fail(message: str) -> None:
    ERRORS.append(message)


def warn(message: str) -> None:
    WARNINGS.append(message)


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def run_rg(pattern: str, paths: list[str], globs: list[str] | None = None) -> list[str]:
    cmd = ["rg", "-n", pattern]
    for glob in globs or []:
        cmd += ["--glob", glob]
    cmd += paths
    result = subprocess.run(cmd, cwd=ROOT, text=True, capture_output=True)
    if result.returncode == 0:
        return [line for line in result.stdout.splitlines() if line.strip()]
    if result.returncode == 1:
        return []
    fail(f"ripgrep falhou para {pattern!r}: {result.stderr.strip()}")
    return []


def strip_dart_comments_and_strings(source: str) -> str:
    # Scanner leve para validar balanceamento sem depender do SDK Dart.
    out: list[str] = []
    i = 0
    n = len(source)
    state = "code"
    quote = ""
    triple = False
    while i < n:
        c = source[i]
        nxt = source[i + 1] if i + 1 < n else ""
        if state == "code":
            if c == "/" and nxt == "/":
                state = "line_comment"
                out += "  "
                i += 2
                continue
            if c == "/" and nxt == "*":
                state = "block_comment"
                out += "  "
                i += 2
                continue
            if c in ("'", '"'):
                quote = c
                triple = source[i:i+3] == c * 3
                state = "string"
                out += "   " if triple else " "
                i += 3 if triple else 1
                continue
            out.append(c)
            i += 1
            continue
        if state == "line_comment":
            if c == "\n":
                state = "code"
                out.append("\n")
            else:
                out.append(" ")
            i += 1
            continue
        if state == "block_comment":
            if c == "*" and nxt == "/":
                state = "code"
                out += "  "
                i += 2
            else:
                out.append("\n" if c == "\n" else " ")
                i += 1
            continue
        if state == "string":
            if c == "\\":
                out += "  "
                i += 2
                continue
            if triple and source[i:i+3] == quote * 3:
                state = "code"
                out += "   "
                i += 3
                continue
            if not triple and c == quote:
                state = "code"
                out.append(" ")
                i += 1
                continue
            out.append("\n" if c == "\n" else " ")
            i += 1
    if state in {"string", "block_comment"}:
        fail(f"Dart contém string/comentário não encerrado")
    return "".join(out)


def validate_balanced_dart(path: Path) -> None:
    source = path.read_text(encoding="utf-8")
    clean = strip_dart_comments_and_strings(source)
    pairs = {')': '(', ']': '[', '}': '{'}
    stack: list[tuple[str, int]] = []
    for index, char in enumerate(clean):
        if char in "([{":
            stack.append((char, index))
        elif char in pairs:
            if not stack or stack[-1][0] != pairs[char]:
                line = clean.count("\n", 0, index) + 1
                fail(f"{path.relative_to(ROOT)}:{line}: delimitador {char} sem par")
                return
            stack.pop()
    if stack:
        char, index = stack[-1]
        line = clean.count("\n", 0, index) + 1
        fail(f"{path.relative_to(ROOT)}:{line}: delimitador {char} não encerrado")


def main() -> int:
    # JSON
    json_files = [
        "apps/admin_panel/package.json",
        "apps/admin_panel/tsconfig.json",
        "apps/admin_panel/tsconfig.node.json",
    ]
    for rel in json_files:
        path = ROOT / rel
        if path.exists():
            json.loads(path.read_text(encoding="utf-8"))
    ok(f"JSON válido ({len(json_files)} arquivos principais)")

    # YAML
    for rel in ["apps/client_app/pubspec.yaml", "apps/driver_app/pubspec.yaml"]:
        data = yaml.safe_load(read(rel))
        deps = data.get("dependencies", {})
        if "mapbox_maps_flutter" not in deps:
            fail(f"{rel}: mapbox_maps_flutter ausente")
        for obsolete in ("google_maps_flutter", "maplibre_gl", "geocoding"):
            if obsolete in deps:
                fail(f"{rel}: dependência obsoleta ainda presente: {obsolete}")
    ok("pubspecs válidos e usando Mapbox")

    # XML / plist
    xml_paths = list((ROOT / "apps/client_app/android").rglob("*.xml")) + list((ROOT / "apps/driver_app/android").rglob("*.xml"))
    for path in xml_paths:
        ElementTree.parse(path)
    plist_paths = list((ROOT / "apps/client_app/ios").rglob("*.plist")) + list((ROOT / "apps/driver_app/ios").rglob("*.plist"))
    for path in plist_paths:
        with path.open("rb") as handle:
            plistlib.load(handle)
    ok(f"Android XML e iOS plist válidos ({len(xml_paths)} XML, {len(plist_paths)} plist)")

    # Env e estilos
    for app in ("client_app", "driver_app"):
        env = read(f"apps/{app}/.env")
        token = re.search(r"^MAPBOX_ACCESS_TOKEN=(.+)$", env, re.MULTILINE)
        if not token or not token.group(1).strip().startswith("pk."):
            fail(f"apps/{app}/.env: token público Mapbox ausente/inválido")
        for name in ("MAPBOX_STYLE_LIGHT", "MAPBOX_STYLE_DARK"):
            if not re.search(rf"^{name}=mapbox://styles/", env, re.MULTILINE):
                fail(f"apps/{app}/.env: {name} ausente/inválido")
    admin_env = read("apps/admin_panel/.env")
    if not re.search(r"^VITE_MAPBOX_ACCESS_TOKEN=pk\.", admin_env, re.MULTILINE):
        fail("apps/admin_panel/.env: token público Mapbox ausente/inválido")
    ok("Tokens públicos e estilos claro/escuro configurados nos três front-ends")

    # Referências antigas em código ativo.
    obsolete_flutter = run_rg(
        r"google_maps_flutter|maplibre_gl|package:geocoding|GoogleMap\b|MapLibreMap\b",
        ["apps/client_app", "apps/driver_app"],
        ["*.dart", "pubspec.yaml"],
    )
    if obsolete_flutter:
        fail("Referências Flutter antigas:\n" + "\n".join(obsolete_flutter))
    obsolete_admin = run_rg(
        r"maplibre-gl|google\.maps|@react-google-maps|leaflet",
        ["apps/admin_panel/src", "apps/admin_panel/package.json"],
    )
    if obsolete_admin:
        fail("Referências admin antigas:\n" + "\n".join(obsolete_admin))
    obsolete_backend = run_rg(
        r"osrm|nominatim|maps\.googleapis|googleapis\.com/maps|maplibre",
        ["supabase/functions/route_directions", "supabase/functions/places_autocomplete"],
    )
    if obsolete_backend:
        fail("Referências backend antigas:\n" + "\n".join(obsolete_backend))
    obsolete_android = run_rg(
        r"com\.google\.android\.geo\.API_KEY|MAPS_API_KEY|maplibre",
        ["apps/client_app/android", "apps/driver_app/android"],
    )
    if obsolete_android:
        fail("Metadados Android antigos:\n" + "\n".join(obsolete_android))
    ok("Nenhuma referência Google Maps/MapLibre/OSRM ativa nos módulos migrados")

    # Assets exigidos pelo widget.
    for app in ("client_app", "driver_app"):
        for name in ("car_top.png", "moto_top.png"):
            path = ROOT / f"apps/{app}/assets/vehicles/{name}"
            if not path.exists() or path.stat().st_size == 0:
                fail(f"Asset ausente: {path.relative_to(ROOT)}")
    ok("Assets de veículos Mapbox presentes nos dois apps")

    # Balanceamento estrutural de Dart. Não substitui dart analyze.
    dart_files = list((ROOT / "apps/client_app/lib").rglob("*.dart")) + list((ROOT / "apps/driver_app/lib").rglob("*.dart"))
    for path in dart_files:
        validate_balanced_dart(path)
    ok(f"Balanceamento estrutural Dart validado ({len(dart_files)} arquivos)")

    # Funções sensíveis não podem embutir token público do usuário.
    for rel in ["supabase/functions/route_directions/index.ts", "supabase/functions/places_autocomplete/index.ts"]:
        source = read(rel)
        if "pk.ey" in source or "sk." in source:
            fail(f"{rel}: token embutido no código")
        if "Deno.env.get('MAPBOX_ACCESS_TOKEN')" not in source:
            fail(f"{rel}: secret MAPBOX_ACCESS_TOKEN não lido do ambiente")
    ok("Edge Functions leem token Mapbox de secret, sem credencial embutida")

    print("RiderX Mapbox migration validation")
    print("=" * 38)
    for item in CHECKS:
        print(f"[OK] {item}")
    for item in WARNINGS:
        print(f"[WARN] {item}")
    for item in ERRORS:
        print(f"[ERROR] {item}")
    print(f"\nResumo: {len(CHECKS)} verificações OK, {len(WARNINGS)} avisos, {len(ERRORS)} erros.")
    return 1 if ERRORS else 0


if __name__ == "__main__":
    raise SystemExit(main())
