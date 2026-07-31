# RiderX Hotfix 10.46.9 — Fluidez do “Planeje sua viagem”

## Escopo

O hotfix altera exclusivamente o `client_app` e preserva Mapbox, Supabase, Edge Functions, cálculo de rota/preço, agendamento, passageiro, seleção no mapa, formas de pagamento, motoristas próximos e tracking.

## Gargalos identificados antes da alteração

- O planejador era apresentado como bottom sheet sobre a home, mantendo o Mapbox composto durante a transição e a abertura do teclado.
- O primeiro `requestFocus()` era disparado no primeiro frame, concorrendo com a animação do modal e o `adjustResize`.
- O `MediaQuery.viewInsets.bottom` envolvia o conteúdo completo, provocando rebuild/layout amplo em cada frame do teclado.
- A home principal observava `RideController` e `MapController` de forma ampla, permitindo que mudanças não relacionadas reconstruíssem a árvore pesada do mapa.
- O `didUpdateWidget` do Mapbox disparava sincronização ampla; rota, endpoints, frota, candidatos e veículo eram reconciliados juntos.
- Anotações eram apagadas e recriadas mesmo quando os dados tinham conteúdo equivalente.
- O getter da polyline criava uma nova lista em todas as leituras.
- Os dois `TextField` eram reconstruídos a cada caractere apenas para alternar o botão de limpar.
- O autocomplete limpava resultados ao iniciar a busca e exibia skeleton/shimmer, aumentando trabalho de rasterização durante a digitação.

## Correções aplicadas

### Tela e teclado

- O planner agora abre em `PageRouteBuilder` fullscreen, opaca, com transição curta.
- O mapa da home fica `Offstage`, com `TickerMode` desativado, sem ser descartado.
- O foco inicial é solicitado após a transição (320 ms), com validação de `mounted`, rota atual e foco já existente.
- O `viewInsets` foi isolado no footer; formulário, cabeçalho, chips e lista não dependem diretamente da animação do teclado.
- `adjustResize` foi mantido globalmente para não quebrar outras telas.

### Home e Mapbox

- O build principal usa seletores de estado específicos em vez de observar controllers inteiros.
- Atualizações de frota são interrompidas enquanto o planner está aberto e retomadas ao fechar.
- O Mapbox recebe `updatesPaused`; durante a pausa não altera câmera, rota, endpoints, frota, candidatos ou veículo.
- Ao retornar, ocorre uma única reconciliação consolidada.
- `didUpdateWidget` compara rota, endpoints, frota, candidatos e veículo separadamente.
- Assinaturas por conteúdo evitam `deleteAll()` quando os dados são iguais.
- A anotação do veículo principal é atualizada no lugar com `manager.update()`.

### Polyline, campos e autocomplete

- A polyline agora é uma lista imutável cacheada e só é refeita quando o objeto de rota muda.
- Os `TextField` permanecem estáveis; somente o pequeno conjunto de ações à direita escuta o controller para mostrar/ocultar limpar.
- Debounce de 300 ms, mínimo de 3 caracteres, deduplicação, cache temporário de 2 minutos, limite de 8 resultados e token de geração contra respostas antigas.
- Alterações programáticas dos controllers não disparam busca.
- Resultados anteriores permanecem visíveis durante carregamento, com indicador pequeno.
- Skeleton/shimmer pesado do autocomplete foi removido.

## Arquivos de código modificados

1. `apps/client_app/lib/widgets/trip_planner_sheet.dart`
2. `apps/client_app/lib/views/home/client_home_page.dart`
3. `apps/client_app/lib/widgets/mapbox_app_map_view.dart`
4. `apps/client_app/lib/widgets/app_map_view.dart`
5. `apps/client_app/lib/controllers/map_controller.dart`
6. `apps/client_app/android/app/src/main/AndroidManifest.xml`

## Validação executada neste ambiente

- 24 verificações estáticas específicas do hotfix: **24/24 aprovadas**.
- Delimitadores dos cinco arquivos Dart alterados: balanceados.
- `AndroidManifest.xml`: XML válido.
- Comparação com o projeto original: somente os seis arquivos listados acima foram modificados.

Os comandos Flutter foram tentados, mas o ambiente de execução não possui `flutter` nem `fvm` instalados; todos encerraram com código 127 (`flutter: command not found`). Portanto, não é correto afirmar que `flutter analyze` e o APK foram concluídos aqui.

Execute localmente com a versão configurada pelo projeto:

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter analyze
flutter build apk --debug
```

## Validação manual recomendada em aparelho físico

1. Abrir “Planeje sua viagem”.
2. Abrir o teclado no destino.
3. Alternar rapidamente entre origem e destino.
4. Digitar e apagar endereços.
5. Selecionar uma sugestão.
6. Voltar para o mapa.
7. Editar rota existente.
8. Abrir com motoristas próximos sendo atualizados.
9. Confirmar ausência de perda de foco e respostas antigas.
10. Confirmar retorno ao mapa sem tela branca ou recarga completa.

## Banco de dados

Este hotfix não altera banco, migrations, RLS, Edge Functions, secrets ou configuração Supabase.
