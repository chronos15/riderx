# RiderX — Hotfix 10.39.11

## Correções

### Tema claro da navegação

Os componentes que ainda usavam superfícies escuras fixas foram alterados para usar a paleta real do tema:

- painel de velocidade;
- botões laterais NAV/TOP, 2D/3D, recentralização, som e menu;
- dica de rota alternativa;
- card de ETA e distância.

No tema claro, esses elementos agora usam fundo branco, borda leve, texto preto e sombra suave. No tema escuro, a aparência anterior foi preservada.

### Linhas verdes nas ruas

O estilo `navigation-day-v1` pode carregar camadas de tráfego/congestionamento próprias. Essas linhas não eram a polyline criada pelo RiderX.

Agora, após cada carregamento do estilo Flutter, o app identifica e oculta camadas lineares relacionadas a:

- `traffic`;
- `congestion`;
- `road-speed`.

As camadas `riderx-*` nunca são ocultadas. Portanto, a linha visível da navegação continua sendo a polyline azul principal e, quando existirem, as alternativas cinzas.

Na Activity Android nativa, `MapboxRouteLineView.hideTraffic(style)` é aplicado na inicialização e novamente depois de cada renderização de rota. As camadas de tráfego do estilo também são desativadas.

## Arquivos alterados

- `apps/driver_app/lib/views/home/driver_operation_page.dart`
- `apps/driver_app/lib/widgets/mapbox_app_map_view.dart`
- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt`
- `apps/driver_app/pubspec.yaml`

## Validar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\verify_hotfix_10_39_11.ps1
```

## Executar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_39_11_navigation.ps1 `
  -Action run
```

## Gerar APK

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_39_11_navigation.ps1 `
  -Action apk
```

## Teste visual

1. Ative o tema claro no app do motorista.
2. Abra uma corrida aceita ou em andamento.
3. Confirme que os cards laterais e o card de ETA estão claros.
4. Confirme que não existem linhas verdes paralelas sobre as ruas.
5. Confirme que a polyline principal azul continua visível.
6. Troque para o tema escuro e confirme que os cards voltam à paleta escura.
7. Abra a navegação Mapbox nativa e confirme que a rota não usa segmentos verdes de congestionamento.
