#!/usr/bin/env python3
"""Validações estáticas rápidas da Etapa 10.40 sem depender do Flutter SDK."""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
errors: list[str] = []


def require(condition: bool, message: str) -> None:
    if not condition:
        errors.append(message)


# Android release e orientação.
for app in ("client_app", "driver_app"):
    gradle = (ROOT / "apps" / app / "android/app/build.gradle.kts").read_text(encoding="utf-8")
    release_block = re.search(r"buildTypes\s*\{.*?release\s*\{(.*?)\n\s*}\n\s*}", gradle, re.S)
    require(release_block is not None, f"{app}: bloco release não encontrado.")
    if release_block:
        require('getByName("debug")' not in release_block.group(1), f"{app}: release ainda usa assinatura debug.")
        require('getByName("release")' in release_block.group(1), f"{app}: assinatura release não configurada.")
    require((ROOT / "apps" / app / "android/key.properties.example").exists(), f"{app}: key.properties.example ausente.")

manifest = (ROOT / "apps/driver_app/android/app/src/main/AndroidManifest.xml").read_text(encoding="utf-8")
require('android:screenOrientation="fullSensor"' not in manifest, "Motorista: Activity nativa ainda aceita rotação fullSensor.")
require(manifest.count('android:screenOrientation="portrait"') >= 3, "Motorista: Activities não estão todas fixadas em retrato.")

main_activities = list((ROOT / "apps/driver_app/android/app/src/main/kotlin").rglob("MainActivity.kt"))
require(len(main_activities) == 1, f"Motorista: esperado 1 MainActivity, encontrado {len(main_activities)}.")
if main_activities:
    require("package com.insiders.riderxdriver" in main_activities[0].read_text(encoding="utf-8"), "Motorista: package da MainActivity incorreto.")

# Testes e configuração de repositório.
require((ROOT / ".gitignore").exists(), ".gitignore ausente.")
gitignore = (ROOT / ".gitignore").read_text(encoding="utf-8")
require("**/.env" in gitignore and "**/*.jks" in gitignore, ".gitignore não protege ambientes/keystores.")
for app in ("client_app", "driver_app"):
    test = (ROOT / "apps" / app / "test/widget_test.dart").read_text(encoding="utf-8")
    require("Counter increments smoke test" not in test, f"{app}: teste padrão do contador ainda presente.")
    require("flutter_lints" in (ROOT / "apps" / app / "pubspec.yaml").read_text(encoding="utf-8"), f"{app}: flutter_lints ausente.")

# Backend: cotação autoritativa, Stripe-only e filtro de GPS.
request_ride = (ROOT / "supabase/functions/request_ride/index.ts").read_text(encoding="utf-8")
require("authoritativeRouteEstimate" in request_ride, "request_ride não calcula rota no servidor.")
require("p_estimated_distance_km: body.estimated_distance_km" not in request_ride, "request_ride ainda confia na distância enviada pelo app.")
require("source: 'mapbox_server'" in request_ride, "request_ride não identifica a fonte autoritativa da cotação.")

migration = ROOT / "supabase/migrations/033_stage10_40_stability_pilot.sql"
require(migration.exists(), "Migration 033 da Etapa 10.40 ausente.")
if migration.exists():
    sql = migration.read_text(encoding="utf-8")
    require("calculate_filtered_ride_distance_km" in sql, "Filtro financeiro de GPS ausente.")
    require("normalize_stripe_only_provider" in sql, "Normalização Stripe-only ausente.")
    require("else 'mercado_pago'" not in sql, "Migration 033 ainda atribui Mercado Pago.")
    require(sql.count("$$") % 2 == 0, "Migration 033 possui delimitadores $$ desbalanceados.")

# Toda tabela pública criada pelas migrations deve ter RLS habilitada em algum ponto.
all_sql = "\n".join(p.read_text(encoding="utf-8", errors="ignore") for p in sorted((ROOT / "supabase/migrations").glob("*.sql")))
tables = set(re.findall(r"create\s+table\s+(?:if\s+not\s+exists\s+)?public\.([a-zA-Z0-9_]+)", all_sql, re.I))
rls = set(re.findall(r"alter\s+table\s+(?:if\s+exists\s+)?public\.([a-zA-Z0-9_]+)\s+enable\s+row\s+level\s+security", all_sql, re.I))
missing_rls = sorted(tables - rls)
require(not missing_rls, f"Tabelas sem RLS: {', '.join(missing_rls)}")

# Migrações numeradas não podem ter prefixos duplicados.
prefixes: dict[str, list[str]] = {}
for path in sorted((ROOT / "supabase/migrations").glob("*.sql")):
    match = re.match(r"(\d+)_", path.name)
    if match:
        prefixes.setdefault(match.group(1), []).append(path.name)
for prefix, names in prefixes.items():
    require(len(names) == 1, f"Prefixo de migration duplicado {prefix}: {names}")

if errors:
    print("[RiderX 10.40] FALHOU")
    for error in errors:
        print(f" - {error}")
    sys.exit(1)

print(f"[RiderX 10.40] OK — {len(tables)} tabelas públicas com RLS; release, testes, Stripe e GPS validados.")
