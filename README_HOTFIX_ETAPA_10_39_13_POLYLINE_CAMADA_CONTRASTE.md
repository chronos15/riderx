# RiderX Hotfix 10.39.13 — Polyline, camada e contraste

Base: Hotfix 10.39.12.

## Problemas corrigidos

1. A polyline principal estava larga demais durante a corrida.
2. Em determinados níveis de zoom, a rota ficava encoberta por camadas de rua.
3. As rotas alternativas usavam um cinza próximo ao asfalto e quase desapareciam.

## Correção no mapa Flutter realmente exibido na corrida

Arquivo:

`apps/driver_app/lib/widgets/mapbox_app_map_view.dart`

### Largura principal

No modo NAV da corrida:

- contorno: `38.0` → `29.0`;
- linha azul: `26.0` → `19.5`;
- borda interna: `2.6` → `1.8`.

No Top View:

- contorno: `24.0` → `19.0`;
- linha azul: `16.0` → `13.0`.

### Ordem das camadas

A implementação anterior procurava apenas o primeiro layer do tipo `symbol` e colocava a rota abaixo dele. Alguns estilos possuem outras camadas físicas depois desse primeiro símbolo, permitindo que ruas, pontes ou túneis encobrissem a rota.

O Hotfix 10.39.13 encontra o último layer físico do estilo e usa o primeiro `symbol` posterior como âncora. Dessa forma, a rota fica:

- acima de ruas, túneis, pontes, prédios e preenchimentos;
- abaixo de textos e ícones, quando o estilo oferece uma âncora adequada;
- no topo como fallback, quando não existe uma âncora segura.

### Rotas alternativas

Tema claro:

- linha cinza escura `#3F4A58`;
- casing branco quase opaco.

Tema escuro:

- linha cinza clara `#E2E8F0`;
- casing escuro.

A alternativa continua visualmente secundária, mas agora se diferencia do asfalto.

## Navegação Android nativa

Arquivo:

`apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt`

Foram reduzidas as expressões de escala da rota principal e configurado `RouteLineColorResources` para aplicar o mesmo contraste das alternativas no tema claro e escuro.

## Executar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_39_13_navigation.ps1 `
  -Action run
```

## Gerar APK

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_39_13_navigation.ps1 `
  -Action apk
```

## Teste visual obrigatório

1. Inicie ou restaure uma corrida em andamento.
2. Teste NAV e Top View em tema claro e escuro.
3. Afaste o zoom e confirme que a rota azul continua acima da rua.
4. Aproxime o zoom e confirme que a linha não ocupa toda a via.
5. Quando existirem alternativas, confirme que o cinza é claramente visível e tocável.
6. Confirme que linhas verdes de tráfego não voltaram.
