#!/usr/bin/env python3
"""Prepara e valida arquivos .env do Rider X sem expor valores sensíveis."""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TARGETS = {
    "client": ROOT / "apps/client_app/.env",
    "driver": ROOT / "apps/driver_app/.env",
    "admin": ROOT / "apps/admin_panel/.env",
}
PUBLIC_ENV_MAPPINGS = {
    "client": {
        "SUPABASE_URL": "SUPABASE_URL",
        "SUPABASE_ANON_KEY": "SUPABASE_ANON_KEY",
        "MAPBOX_ACCESS_TOKEN": "MAPBOX_ACCESS_TOKEN",
        "PUBLIC_TRACKING_BASE_URL": "PUBLIC_TRACKING_BASE_URL",
    },
    "driver": {
        "SUPABASE_URL": "SUPABASE_URL",
        "SUPABASE_ANON_KEY": "SUPABASE_ANON_KEY",
        "MAPBOX_ACCESS_TOKEN": "MAPBOX_ACCESS_TOKEN",
        "PUBLIC_TRACKING_BASE_URL": "PUBLIC_TRACKING_BASE_URL",
    },
    "admin": {
        "VITE_SUPABASE_URL": "VITE_SUPABASE_URL",
        "VITE_SUPABASE_ANON_KEY": "VITE_SUPABASE_ANON_KEY",
        "VITE_MAPBOX_ACCESS_TOKEN": "VITE_MAPBOX_ACCESS_TOKEN",
    },
}
PLACEHOLDER_MARKERS = (
    "seu-projeto", "sua_chave", "seu_token", "example.com", "SEU_TOKEN",
)
FORBIDDEN_FRONTEND_KEYS = {
    "SUPABASE_SERVICE_ROLE_KEY",
    "STRIPE_SECRET_KEY",
    "STRIPE_WEBHOOK_SECRET",
    "STRIPE_CONNECT_WEBHOOK_SECRET",
    "MAPBOX_DOWNLOADS_TOKEN",
    "FCM_SERVER_KEY",
}
FORBIDDEN_VALUE_PATTERNS = (
    re.compile(r"(?:^|[^A-Za-z0-9])sk_(?:live|test)_[A-Za-z0-9]+", re.I),
    re.compile(r"(?:^|[^A-Za-z0-9])rk_(?:live|test)_[A-Za-z0-9]+", re.I),
    re.compile(r"(?:^|[^A-Za-z0-9])sk\.[A-Za-z0-9._-]{20,}", re.I),
    re.compile(r"service_role", re.I),
)


def read_env(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for raw in path.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip().strip('"').strip("'")
    return values


def is_placeholder(value: str) -> bool:
    lowered = value.lower()
    return any(marker.lower() in lowered for marker in PLACEHOLDER_MARKERS)


def write_env_values(path: Path, updates: dict[str, str]) -> None:
    lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
    indexes: dict[str, int] = {}
    for index, raw in enumerate(lines):
        if raw.lstrip().startswith("#") or "=" not in raw:
            continue
        indexes[raw.split("=", 1)[0].strip()] = index
    for key, value in updates.items():
        if not value:
            continue
        line = f"{key}={value}"
        if key in indexes:
            lines[indexes[key]] = line
        else:
            lines.append(line)
    path.write_text("\n".join(lines).rstrip() + "\n", encoding="utf-8")


def public_status(values: dict[str, str]) -> dict[str, object]:
    return {
        "configuredKeys": sorted(k for k, v in values.items() if v),
        "emptyKeys": sorted(k for k, v in values.items() if not v),
        "mapboxPublicToken": values.get("MAPBOX_ACCESS_TOKEN", values.get("VITE_MAPBOX_ACCESS_TOKEN", "")).startswith("pk."),
        "supabaseUrlConfigured": bool(values.get("SUPABASE_URL", values.get("VITE_SUPABASE_URL", ""))),
        "supabaseAnonKeyConfigured": bool(values.get("SUPABASE_ANON_KEY", values.get("VITE_SUPABASE_ANON_KEY", ""))),
    }


def validate_target(name: str, path: Path, mode: str, inject_from_environment: bool) -> tuple[list[str], list[str], bool]:
    warnings: list[str] = []
    errors: list[str] = []
    created = False
    example = path.with_name(".env.example")
    if not path.exists():
        if not example.exists():
            return warnings, [f"{path.relative_to(ROOT)} e seu .env.example estão ausentes."], created
        shutil.copy2(example, path)
        created = True
        warnings.append(f"{path.relative_to(ROOT)} criado a partir do exemplo; configure os valores locais.")

    if inject_from_environment:
        updates = {target_key: os.environ.get(source_key, "") for target_key, source_key in PUBLIC_ENV_MAPPINGS[name].items()}
        write_env_values(path, updates)

    values = read_env(path)
    forbidden_keys = sorted(FORBIDDEN_FRONTEND_KEYS.intersection(values))
    if forbidden_keys:
        errors.append(f"{path.relative_to(ROOT)} contém chaves proibidas no front-end: {', '.join(forbidden_keys)}")

    for key, value in values.items():
        if value and any(pattern.search(value) for pattern in FORBIDDEN_VALUE_PATTERNS):
            errors.append(f"{path.relative_to(ROOT)} contém valor sensível em {key}.")

    if name == "admin":
        supabase_url = values.get("VITE_SUPABASE_URL", "")
        anon_key = values.get("VITE_SUPABASE_ANON_KEY", "")
        mapbox = values.get("VITE_MAPBOX_ACCESS_TOKEN", "")
    else:
        supabase_url = values.get("SUPABASE_URL", "")
        anon_key = values.get("SUPABASE_ANON_KEY", "")
        mapbox = values.get("MAPBOX_ACCESS_TOKEN", "")

    missing = []
    if not supabase_url or is_placeholder(supabase_url):
        missing.append("URL Supabase")
    elif not re.match(r"^https?://[^/]+", supabase_url):
        errors.append(f"{path.relative_to(ROOT)} possui URL Supabase inválida.")
    if not anon_key or is_placeholder(anon_key):
        missing.append("anon key Supabase")
    if not mapbox or is_placeholder(mapbox):
        missing.append("token público Mapbox")
    elif not mapbox.startswith("pk."):
        errors.append(f"{path.relative_to(ROOT)} deve usar token Mapbox público iniciado por pk.")

    if missing:
        message = f"{path.relative_to(ROOT)} ainda não configurou: {', '.join(missing)}."
        if mode == "release":
            errors.append(message)
        else:
            warnings.append(message)

    return warnings, errors, created


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--mode", choices=("ci", "development", "release"), default="development")
    parser.add_argument("--report", default="artifacts/release_candidate/env-preflight.json")
    parser.add_argument("--inject-from-environment", action="store_true", help="grava somente variáveis públicas permitidas")
    args = parser.parse_args()

    report: dict[str, object] = {
        "stage": "10.42",
        "mode": args.mode,
        "generatedAt": datetime.now(timezone.utc).isoformat(),
        "targets": {},
        "warnings": [],
        "errors": [],
    }
    all_warnings: list[str] = []
    all_errors: list[str] = []

    for name, path in TARGETS.items():
        warnings, errors, created = validate_target(name, path, args.mode, args.inject_from_environment)
        all_warnings.extend(warnings)
        all_errors.extend(errors)
        values = read_env(path) if path.exists() else {}
        report["targets"][name] = {
            "path": str(path.relative_to(ROOT)).replace("\\", "/"),
            "createdFromExample": created,
            **public_status(values),
        }

    report["warnings"] = all_warnings
    report["errors"] = all_errors
    report_path = ROOT / args.report
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    for warning in all_warnings:
        print(f"[WARN] {warning}")
    for error in all_errors:
        print(f"[FAIL] {error}")
    if all_errors:
        return 1
    print(f"[OK] Ambiente Rider X validado em modo {args.mode}; relatório sem valores sensíveis: {report_path.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
