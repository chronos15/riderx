# RiderX — Hotfix 10.40.5

## Navegação nativa com proporções da UI antiga

Este hotfix mantém `RiderXNavigationActivity` e o Mapbox Navigation SDK como a navegação principal. O motor nativo continua responsável por:

- map matching;
- reroute automático;
- instruções por voz;
- manobras e progresso da viagem;
- câmera NAV/TOP;
- modos 2D/3D;
- rotas alternativas;
- toque para selecionar alternativa;
- visão geral da rota;
- recentralização manual.

A alteração é exclusivamente visual e não troca o motor nativo pelo mapa Flutter.

## Ajustes realizados

### Seta nativa

O asset oficial do Navigation SDK foi mantido. A escala, que chegava a `8.7x`, passou para:

```text
zoom 10: 0.95
zoom 14: 1.08
zoom 18: 1.24
zoom 22: 1.38
```

Assim, a seta continua fluida e alinhada pelo `COURSE`, mas não cobre a rua.

### Polyline principal

No zoom 18, a linha principal caiu de `32` para `9` e o contorno de `42` para `13`. Alternativas também foram afinadas, mantendo uma área de toque ampla para seleção.

### Zoom e câmera

O zoom nativo aprovado foi preservado:

```text
Retrato: 19.45
Paisagem: 19.65
TOP: 17.20
```

Pitch, bearing, map matching e transições da câmera não foram alterados.

### Controles

Os controles nativos foram ajustados para o padrão visual antigo:

- botões de `58 x 58 dp`;
- cantos de `18 dp`;
- trilho lateral mais leve;
- NAV/TOP, 2D/3D, som, visão geral e recentralização preservados;
- painel inferior e instruções nativas preservados.

## Versão

```text
Motorista: 1.0.21+37
```

## Executar

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_5_native_navigation_ui.ps1 `
  -Action run
```

## Gerar APK debug

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_5_native_navigation_ui.ps1 `
  -Action apk-debug
```

Não há migration, alteração no Supabase ou Edge Function neste hotfix.
