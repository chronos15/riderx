#!/usr/bin/env python3
from __future__ import annotations

from pathlib import Path
import hashlib
import sys

ROOT = Path(__file__).resolve().parents[1]
BASELINE = Path('/mnt/data/riderx_104034_baseline')

checks: list[tuple[str, bool]] = []

def text(relative: str) -> str:
    return (ROOT / relative).read_text(encoding='utf-8')

def check(label: str, condition: bool) -> None:
    checks.append((label, bool(condition)))

native_path = 'apps/client_app/android/app/src/main/kotlin/com/insiders/riderx/RiderXClientRideMap.kt'
smoother_path = 'apps/client_app/android/app/src/main/kotlin/com/insiders/riderx/RiderXClientDriverMotionSmoother.kt'
widget_path = 'apps/client_app/lib/widgets/native_driver_tracking_map.dart'
controller_path = 'apps/client_app/lib/controllers/ride_controller.dart'
home_path = 'apps/client_app/lib/views/home/client_home_page.dart'

native = text(native_path)
smoother = text(smoother_path)
widget = text(widget_path)
controller = text(controller_path)
home = text(home_path)

check('novo método nativo updateDriverLocation', '"updateDriverLocation"' in native)
check('configuração usa método separado', '"updateConfiguration"' in native)
check('compatibilidade temporária com update antigo', '"update" ->' in native)
check('não existe duração fixa de 260 ms no mapa do cliente', '260L' not in native and '260 ms' not in native)
check('duração do puck vem da decisão adaptativa', 'duration = decision.durationMs' in native)
check('bearing usa duração adaptativa', 'duration = decision.bearingDurationMs' in native)
check('precisão real é lida do payload', 'source["accuracyMeters"]' in native)
check('precisão não é mais fixada em 5 m', '.horizontalAccuracy(5.0)' not in native)
check('Location usa precisão resolvida', '.horizontalAccuracy(accuracy)' in native)
check('keypoints da rota são entregues ao provider', 'keyPoints = keyPoints' in native)
check('última localização é usada primeiro ao recentralizar', 'val driver = navigationLocationProvider.lastLocation' in native)
check('mapa continua com puck nativo', 'NavigationLocationProvider()' in native and 'LocationPuck2D(' in native)
check('mapa continua em TOP sem recentralização automática', '"automaticRecentering" to false' in native and '"topView" to true' in native)
check('FPS máximo continua em 60', 'setMaximumFps(60)' in native)
check('rota continua abaixo do puck', 'belowLayerId = LocationComponentConstants.LOCATION_INDICATOR_LAYER' in native)

check('planejador nativo existe', 'class RiderXClientDriverMotionSmoother' in smoother)
check('intervalo real usa timestamp e chegada', 'sourceDelta' in smoother and 'arrivalDelta' in smoother)
check('800/1000 ms usam fator próximo de 86%', 'safeInterval * 0.86' in smoother)
check('intervalos maiores usam fator limitado', 'safeInterval * 0.78' in smoother and '1_100L' in smoother)
check('gap longo começa após 3 segundos', 'LONG_GAP_MS = 3_000L' in smoother)
check('gap longo tem correção controlada', 'distanceMeters <= 35.0' in smoother and '1_350L' in smoother)
check('não há previsão de alvo futuro', 'predict' not in smoother.lower() and 'forecast' not in smoother.lower())
check('movimento é projetado na rota', 'route.project(' in smoother and 'route.subpath(' in smoother)
check('keypoints são densificados', 'MAX_KEY_POINT_SPACING_METERS = 7.5' in smoother)
check('quantidade de keypoints é limitada', 'MAX_KEY_POINTS = 48' in smoother)
check('ruído parado é ignorado', 'stationaryNoiseRadius' in smoother)
check('pequenos recuos são ignorados', 'backwardNoiseTolerance' in smoother and 'return null' in smoother)
check('saltos impossíveis são rejeitados', 'MAX_PLAUSIBLE_SPEED_MPS' in smoother)
check('bearing combina geometria e valor reportado', 'resolveBearing(' in smoother and 'validGeometry' in smoother and 'validReported' in smoother)
check('bearing responde rápido em curvas', 'pathHasSharpTurn(path)' in smoother and '380L' in smoother)
check('rota pode ser substituída em reroute', 'routeRevision++' in smoother and 'routeWasChangedDuringPlan' in smoother)

check('Flutter envia localização em chamada leve', "'updateDriverLocation'" in widget)
check('Flutter envia configuração separadamente', "'updateConfiguration'" in widget)
check('widget possui payload de localização separado', '_locationPayload(' in widget)
check('widget possui assinatura de configuração separada', '_configurationSignature(' in widget)
check('widget escuta ValueListenable sem frames no MethodChannel', 'ValueListenable<DriverLocationModel?>' in widget and 'addListener(_onDriverLocationChanged)' in widget)
check('payload inclui precisão real', "'accuracyMeters': location.accuracyMeters" in widget)
check('payload inclui timestamp da origem', "'locationTimestampMs'" in widget)
check('rota usa seis casas na assinatura', 'point.latitude.toStringAsFixed(6)' in widget)

check('controller expõe alvo por ValueNotifier', 'driverTrackingTarget' in controller and 'ValueNotifier<DriverLocationModel?>' in controller)
check('uma atualização Realtime gera um alvo imutável', 'driverTrackingTarget.value = DriverLocationModel(' in controller)
check('controller propaga precisão', 'driverAccuracyMeters = location.accuracyMeters' in controller)
check('rebuild depende de métricas/estado', 'if (!hadDriverPosition || forceRoute || metricsChanged)' in controller)
check('distância visual usa bucket de 100 m', '_distanceDisplayBucket' in controller)
check('rota nativa estável é exposta', 'nativeTrackingRoutePoints => _liveRouteGeometry' in controller)
check('notifier é descartado', 'driverTrackingTarget.dispose()' in controller)
check('Home entrega rota estável ao mapa nativo', 'nativeTrackingRoute = liveTracking' in home and 'routePoints: nativeTrackingRoute' in home)
check('Home entrega notifier direto ao mapa', 'driverLocationListenable:' in home and 'ride.driverTrackingTarget' in home)

# Escopo: nenhum arquivo do motorista pode mudar em relação ao pacote-base.
driver_unchanged = True
if BASELINE.exists():
    current_driver = ROOT / 'apps/driver_app'
    base_driver = BASELINE / 'apps/driver_app'
    current_files = {p.relative_to(current_driver): p for p in current_driver.rglob('*') if p.is_file()}
    base_files = {p.relative_to(base_driver): p for p in base_driver.rglob('*') if p.is_file()}
    if current_files.keys() != base_files.keys():
        driver_unchanged = False
    else:
        for rel in current_files:
            if hashlib.sha256(current_files[rel].read_bytes()).digest() != hashlib.sha256(base_files[rel].read_bytes()).digest():
                driver_unchanged = False
                break
check('app motorista não foi alterado', driver_unchanged)

failed = [label for label, ok in checks if not ok]
for index, (label, ok) in enumerate(checks, start=1):
    print(f'[{"OK" if ok else "FALHA"}] {index:02d} - {label}')
print(f'\nResultado: {len(checks) - len(failed)}/{len(checks)} verificações aprovadas.')
if failed:
    print('Falhas:')
    for label in failed:
        print(f'- {label}')
    sys.exit(1)
