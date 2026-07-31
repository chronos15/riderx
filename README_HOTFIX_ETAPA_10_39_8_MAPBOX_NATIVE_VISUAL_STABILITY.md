# Rider X — Hotfix 10.39.8

Este hotfix foi criado sobre o conteúdo real do Hotfix 10.39.7. O escopo está restrito às Activities Android nativas do Mapbox e ao tema usado por elas.

## Free Drive

- puck oficial Mapbox reduzido de forma independente da navegação ativa;
- escala entre `1.05` e `1.62`, conforme o zoom;
- mapa claro usando `NavigationStyles.NAVIGATION_DAY_STYLE`;
- mapa escuro usando `NavigationStyles.NAVIGATION_NIGHT_STYLE`;
- botão 3D ativa inclinação e uma `FillExtrusionLayer` real de edifícios;
- botão 2D remove inclinação e oculta as extrusões;
- NAV/TOP e recentralização permanecem disponíveis.

## Navegação com corrida

- puck oficial `mapbox_navigation_puck_icon` com escala própria entre `6.0` e `8.7`;
- câmera de acompanhamento mais próxima: zoom `19.45` em retrato e `19.65` em paisagem;
- edifícios 3D reais no modo 3D;
- linha principal ampliada, com largura de até `82` e contorno de até `96` na expressão do SDK;
- `vanishingRouteLine` desativada;
- `RouteProgressObserver` não redesenha a route line;
- somente alterações reais da geometria principal chegam ao renderer;
- mudanças repetidas de alternativas/trânsito com a mesma geometria são descartadas;
- a linha anterior fica visível enquanto a nova geometria é preparada;
- renderizações são serializadas e colapsadas por debounce;
- toque/movimento no mapa desativa o acompanhamento automático;
- a câmera só volta a seguir depois de tocar no botão de recentralização;
- a dica de rota alternativa aparece somente ao tocar no mapa e some após 5 segundos.

## Tema claro e escuro

As duas Activities definem `localNightMode` antes da inflação, usam temas explícitos e reaplicam a paleta após o resume. No tema claro, cards e controles recebem superfície branca com textos/ícones escuros. No tema escuro, recebem superfície escura com textos/ícones claros.

## Edifícios 3D

O novo `RiderXMap3DBuildingsController` cria uma `FillExtrusionLayer` sobre a source-layer `building`, usando altura e base reais fornecidas pelo estilo Mapbox. A camada é compartilhada pelo Free Drive e pela navegação ativa.

## Arquivos funcionais alterados

- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt`
- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt`
- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXMap3DBuildingsController.kt` (novo)
- `apps/driver_app/android/app/src/main/res/values/styles.xml`

## Verificação

Depois de extrair o patch na raiz do repositório:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\verify_hotfix_10_39_8.ps1
```

A saída esperada é:

```text
Hotfix 10.39.8 aplicado corretamente.
```

## Build local

```powershell
cd apps\driver_app
flutter clean
Remove-Item -Recurse -Force .\android\.gradle -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force .\build -ErrorAction SilentlyContinue
flutter pub get
flutter run
```
