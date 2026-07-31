# Rider X — Hotfix 10.22.1

Corrige a falha de compilação do app Motorista com `flutter_compass 0.8.1`:

```text
The getter 'headingForCamera' isn't defined for the type 'CompassEvent'.
```

## Causa

Na versão `0.8.1`, a propriedade disponível em `CompassEvent` é
`headingForCameraMode`, e não `headingForCamera`.

## Correção

```dart
final raw = event.headingForCameraMode ?? event.heading;
```

O fallback para `event.heading` permanece ativo para aparelhos ou plataformas
que não retornem o valor específico para o modo de câmera.

## Execução

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_22_1_driver.ps1 `
  -FlutterAction driver
```

Ou manualmente:

```powershell
cd apps\driver_app
fvm flutter clean
fvm flutter pub get
fvm flutter run
```

Não é necessário executar `supabase db push` nem publicar Edge Functions.

Versão do Motorista: `1.0.6+21`.
