# Relatório de validação — Hotfix 10.33

## Resultado executado neste ambiente

| Verificação | Resultado |
|---|---|
| Auditoria estrutural da navegação | PASS — 15/15 invariantes |
| Balanceamento léxico de arquivos Dart | PASS — 70 arquivos |
| Leitura do `pubspec.yaml` | PASS — versão `1.0.10+25` |
| Simulação de progresso em rota reta | PASS |
| Simulação de cruzamento/ramo futuro | PASS |
| Simulação de jitter para trás | PASS |
| Simulação de seleção por heading | PASS |
| Integridade do ZIP completo | PASS |
| Integridade do ZIP de patch | PASS |
| Patch sem `.env` | PASS |
| Script sem FVM | PASS |

## Validação que precisa ser executada no computador com Flutter

O container usado para preparar a entrega não possui Flutter SDK. Portanto, não foi possível executar aqui:

```powershell
flutter analyze
flutter test
flutter run
```

Essas ações estão prontas no script:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_33_navigation_audit.ps1 `
  -Action analyze

powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_33_navigation_audit.ps1 `
  -Action test
```

## Critérios de aceite no aparelho

- mapa não reinicia durante polling ou GPS;
- veículo não volta para posição antiga após resposta de rota;
- polyline não é alterada em cada frame;
- câmera não escolhe outro segmento em cruzamentos;
- rota não recalcula em trecho reto;
- um desvio isolado de GPS não dispara recálculo;
- desvio real sustentado gera uma única nova rota;
- a linha reta provisória não é exibida como rota viária;
- o carrinho permanece suave e alinhado ao sentido do movimento.
