# RiderX — Hotfix 10.40.1

## Chamada do motorista cortada e tela preta

Este hotfix corrige a apresentação mostrada no print em que apenas o final do botão **Aceitar** aparecia no topo da tela e o restante ficava preto.

## Causa

A chamada era montada como um `Positioned` sobre a `PlatformView` do Mapbox. Em alguns Androids, principalmente durante a abertura por notificação, modo pop-up ou transição de janela:

- a Activity podia receber temporariamente uma altura muito pequena;
- o card completo era calculado para uma tela normal e subia para fora da área visível;
- a superfície nativa do Mapbox podia ficar preta ao ser recomposta sob o card.

## Correção aplicada

- A chamada passou a usar uma tela Flutter exclusiva e de tamanho total.
- O Mapbox não é mantido por baixo do card durante os poucos segundos de aceite.
- Em telas normais, o card completo aparece alinhado na parte inferior.
- Em janelas com menos de 500 dp de altura, entra um card compacto com:
  - valor;
  - distância até o cliente;
  - duração/distância da viagem;
  - origem e destino;
  - botão Aceitar com contador;
  - botão para dispensar.
- O card continua rolável em aparelhos pequenos ou com fonte aumentada.
- O app Motorista foi marcado como não redimensionável e sem Picture-in-Picture, reduzindo aberturas acidentais em janela flutuante.
- Foi adicionado teste para as regras de altura normal, compacta e extremamente reduzida.

## Versão

```text
Motorista: 1.0.17+33
```

## Executar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_1_incoming_offer.ps1 `
  -Action run
```

## Validar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\verify_hotfix_10_40_1.ps1
```

## Gerar APK de teste

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_1_incoming_offer.ps1 `
  -Action apk-debug
```

Para release assinado, continue usando:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\build_release_stage_10_40.ps1 `
  -App driver `
  -Format apk
```

Não há migration ou Edge Function para publicar neste hotfix.
