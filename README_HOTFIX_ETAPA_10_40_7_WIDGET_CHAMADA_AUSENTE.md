# RiderX Hotfix 10.40.7 — widget da chamada ausente

## Correção

O `driver_operation_page.dart` importa:

```dart
import '../../widgets/incoming_offer_layout.dart';
```

Algumas instalações feitas somente pela sequência de patches não receberam esse
arquivo, embora a tela já utilizasse as funções:

- `useCompactIncomingOfferLayout`
- `incomingOfferAvailableHeight`
- `incomingOfferCardMaxHeight`

O Hotfix 10.40.7 inclui novamente o widget obrigatório, seu teste e a versão
consistente da tela de operação do motorista.

## Arquivos principais

- `apps/driver_app/lib/widgets/incoming_offer_layout.dart`
- `apps/driver_app/lib/views/home/driver_operation_page.dart`
- `apps/driver_app/test/incoming_offer_layout_test.dart`
- `scripts/run_hotfix_10_40_7_missing_incoming_offer_widget.ps1`

## Execução

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_7_missing_incoming_offer_widget.ps1 `
  -Action run
```

Para validar sem iniciar o aplicativo:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_7_missing_incoming_offer_widget.ps1 `
  -Action validate
```

## Supabase

Não há migration nem Edge Function nova. Não execute `supabase db push`.
