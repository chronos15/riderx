# RiderX Hotfix 10.40.39

## Escopo

Correção exclusiva do `client_app` sobre o Hotfix 10.40.38.

## Diagnóstico

Enquanto a solicitação estava em `searching`, a alteração de origem/destino era aplicada no `RideController`, mas o mapa continuava desenhando `MapController.route`, que ainda continha a rota do planejamento anterior. Ao restaurar o aplicativo, `get_my_active_ride_rpc` recuperava a solicitação, mas o mapa de planejamento não reconstruía sua polyline a partir das coordenadas persistidas.

O polling e o Realtime também podiam devolver durante alguns instantes uma revisão anterior e substituir o estado recém-aplicado no cliente.

## Correções

- Sincronização explícita da solicitação ativa com o `MapController` quando o status é `awaiting_payment` ou `searching`.
- Aplicação imediata da geometria devolvida por `update_ride_route`.
- Fallback visual local imediato, seguido de rota Mapbox real.
- Chave da rota composta por solicitação, revisão, origem e destino.
- Proteção contra respostas assíncronas antigas.
- Preservação temporária da revisão local mais nova durante polling/Realtime atrasado.
- Restauração da rota, origem e destino ao abrir o app e ao voltar do background.
- Remoção da releitura imediata que podia recolocar a rota anterior após sair do editor.

## Histórico e agendamentos

As telas `Atividade` e `Histórico` agora carregam também `list_my_scheduled_rides_rpc`.

Cada agendamento mostra:

- data e hora;
- origem e destino;
- passageiro, quando informado;
- estado: agendada, cancelada ou expirada.

Agendamentos com status `scheduled` podem ser cancelados. O cliente usa a Edge Function `respond_scheduled_ride` com `keep=false`, preservando as regras já existentes para cancelamento e estorno de pagamento online.

## Arquivos de produto alterados

- `apps/client_app/lib/controllers/map_controller.dart`
- `apps/client_app/lib/controllers/ride_controller.dart`
- `apps/client_app/lib/views/home/client_home_page.dart`
- `apps/client_app/lib/views/home/ride_route_change_page.dart`
- `apps/client_app/lib/views/home/history_page.dart`
- `apps/client_app/lib/views/home/client_experience_pages.dart`

Nenhum arquivo do `driver_app`, Supabase, pagamentos ou fluxo do motorista foi alterado.

## Aplicação

Extraia o ZIP incremental sobre a raiz do Hotfix 10.40.38 e permita a substituição dos arquivos.

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter analyze
flutter run
```

Não é necessário executar `supabase db push` nem publicar Edge Functions.

## Testes

1. Solicite uma corrida e permaneça em `searching`.
2. Altere a origem e confirme que marcador, texto e polyline mudam.
3. Altere o destino e confirme o mesmo comportamento.
4. Feche completamente o app e abra novamente.
5. Confirme que busca, origem, destino e polyline são restaurados.
6. Coloque o app em background, volte e confira a restauração.
7. Abra `Atividade` e `Histórico`.
8. Confirme a seção `Agendadas`.
9. Cancele um agendamento ativo e atualize a lista.
10. Confirme que cancelados/expirados não oferecem novo botão de cancelamento.

## Validações locais

- Hotfix 10.40.39: 38/38 verificações estruturais.
- Regressão Hotfix 10.40.38: 15/15.
- Regressão Hotfix 10.40.37: 74/74.
- `git diff --check`: sem erros de whitespace.
- `flutter analyze`: não executado, pois `flutter` não está instalado neste ambiente.
- Gradle/Kotlin: o Wrapper tentou baixar Gradle 8.13 e falhou por `UnknownHostException`; nenhum arquivo Kotlin foi alterado.
