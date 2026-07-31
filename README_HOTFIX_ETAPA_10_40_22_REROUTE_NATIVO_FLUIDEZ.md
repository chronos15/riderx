# RiderX — Hotfix 10.40.22

## Reroute nativo e navegação do Motorista desacoplada da rede

Este hotfix corrige dois pontos do app Motorista sem substituir a estrutura atual:

1. a rota não era refeita de forma confiável quando o motorista entrava em uma via diferente;
2. o puck/seta apresentava pequenos saltos porque renderização, rebuilds Flutter e sincronização remota ainda disputavam recursos.

Permanecem ativos o Mapbox nativo embutido, NAV/TOP, 2D/3D, temas Light/Dark, polyline em gradiente, puck nativo, voz, cards, estados e regras da corrida.

## Causa do reroute tardio

O mapa embutido estava usando o Navigation SDK como Free Drive. Ele recebia a posição aprimorada e movia o puck, mas não registrava uma `NavigationRoute` como Active Guidance. Sem rota ativa, o `OffRouteObserver` nativo não participa do fluxo e o recálculo ficava dependente do detector Dart e da Edge Function.

Esse fallback aguardava várias amostras, distância mínima, tempo mínimo e cooldown. Por isso o motorista podia percorrer parte da via errada antes da nova polyline aparecer.

## Reroute aplicado

- A rota inicial é solicitada diretamente pelo Router do Mapbox, da posição aprimorada atual até o destino da etapa.
- A resposta é registrada em `MapboxNavigation.setNavigationRoutes`.
- Foram adicionados `RoutesObserver`, `RouteProgressObserver` e `OffRouteObserver`.
- O reroute automático do SDK foi habilitado.
- Ao detectar saída da rota, o SDK tenta recalcular imediatamente.
- Após 1,8 segundo sem uma nova rota, o RiderX dispara uma segunda solicitação nativa usando a posição aprimorada mais recente.
- Falhas temporárias recebem até cinco tentativas com backoff.
- Se o Router nativo continuar indisponível, o detector Dart é reativado como contingência.
- Ao mudar de “indo buscar” para “indo ao destino”, callbacks e retries da rota anterior são invalidados para impedir polyline obsoleta.
- A rota alternativa selecionada também passa a ser registrada como rota ativa no Navigation SDK.

## Movimento fluido e independente do servidor

### Pipeline visual local

O puck e a câmera são atualizados somente pela posição aprimorada/map-matched do Mapbox. O Supabase não participa da renderização.

- Localização nativa solicitada em 400 ms, mínimo de 250 ms.
- Duração da animação calculada pela cadência real entre amostras.
- A transição de posição termina entre 240 e 390 ms.
- A transição de rumo termina entre 220 e 360 ms.
- Fixes antigos ou fora de ordem são ignorados.
- Em baixa velocidade, pequenos ruídos de GNSS não alteram o course da seta.
- O `navigatorPredictionMillis` foi reduzido para 700 ms para evitar antecipação e correção brusca em curvas.
- Sensores inerciais continuam habilitados para perdas curtas de sinal.
- O mapa mantém 60 FPS quando o aparelho permite.

### Flutter e servidor em segundo plano

- O Geolocator Flutter fica em 1 segundo durante a corrida e atende apenas regras, cards e envio remoto.
- O upload da localização ao Supabase é enfileirado e não bloqueia o callback visual nativo.
- Apenas a posição mais recente permanece pendente quando uma requisição está em andamento.
- A nova rota é sincronizada por um executor nativo de thread única.
- A geometria completa em `polyline6` é enviada ao Cliente pelo RPC já existente.
- Para atualizar o estado Flutter, a ponte MethodChannel usa no máximo 240 pontos; o mapa nativo continua renderizando a geometria completa.
- Atualizações Dart antigas não podem sobrescrever a rota nativa enquanto Active Guidance estiver ativo.

## Estrutura preservada

- Nenhuma migration nova.
- Nenhuma Edge Function nova.
- Nenhuma alteração em pagamentos ou matching.
- Nenhuma troca do mapa atual.
- Nenhuma mudança nos estados da corrida.
- O RPC `upsert_ride_navigation_route_rpc` existente continua sendo usado.

## Versão

Motorista: `1.0.35+51`

## Executar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_22_native_reroute_realtime.ps1 `
  -Action run
```

Validação:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_22_native_reroute_realtime.ps1 `
  -Action validate
```

APK debug:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_22_native_reroute_realtime.ps1 `
  -Action apk-debug
```

As opções do Navigation SDK e os observers nativos são criados no processo Android. O script encerra o processo anterior e limpa os caches de build antes do teste.
