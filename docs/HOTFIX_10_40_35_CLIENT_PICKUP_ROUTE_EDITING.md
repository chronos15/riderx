# RiderX Hotfix 10.40.35 — Embarque assistido e alteração segura de rota

## Objetivo

Este hotfix adiciona ao `client_app` três recursos conectados ao mesmo fluxo de rota e tarifa:

1. atalho de localização atual nos campos de origem e destino;
2. escolha de um entre três pontos viários próximos para embarque, antes da solicitação da corrida;
3. alteração da origem antes do embarque e alteração do destino durante a corrida, com recálculo autoritativo, cobrança complementar ou estorno parcial quando o pagamento é online.

## Diagnóstico

O planejador de viagem permitia pesquisa e seleção pelo mapa, mas não havia uma ação rápida por campo para usar a localização atual. A origem escolhida também era enviada diretamente à solicitação, mesmo quando o ponto GPS ficava dentro de um imóvel, estacionamento ou lado inadequado da via.

Depois da aceitação, origem e destino eram tratados como dados imutáveis. Alterá-los apenas no Flutter criaria divergência entre:

- polyline do cliente;
- navegação do motorista;
- distância, duração e tarifa;
- pagamento aprovado;
- valor de repasse do motorista;
- estado salvo em `ride_requests` e `rides`.

Por isso, a alteração foi implementada como uma operação transacional no Supabase, e não como simples edição local.

## 1. Localização atual rápida

Os campos de origem e destino agora possuem um ícone próprio de localização. Há também uma ação rápida abaixo dos campos para aplicar a posição atual ao campo ativo.

Cada botão informa explicitamente qual campo será alterado. Assim, tocar no ícone do destino não depende do foco anterior e não substitui a origem por engano.

O fluxo reaproveita o serviço e as permissões de localização já existentes no aplicativo.

## 2. Três pontos sugeridos para embarque

Após selecionar a modalidade, mas antes do pagamento ou da criação da corrida, o cliente entra na confirmação do ponto de embarque.

A Edge Function `route_directions`, na ação `pickup_candidates`:

1. gera sementes próximas à coordenada escolhida;
2. encaixa cada semente em uma rota viária real usando Mapbox Directions;
3. solicita aproximação pelo meio-fio quando disponível;
4. remove pontos duplicados;
5. rejeita locais com caminhada superior a aproximadamente 140 metros;
6. completa até três alternativas usando a geometria real da rua;
7. faz geocodificação reversa para exibir um endereço útil.

No mapa, os pontos aparecem numerados. O cliente pode tocar no marcador, tocar próximo dele no mapa ou selecionar a opção no painel inferior. A rota e a estimativa são recalculadas para o ponto escolhido. A corrida só é criada após a confirmação.

Se o serviço externo não retornar alternativas suficientes, o ponto original é preservado como fallback seguro; não são inventadas coordenadas arbitrárias fora da rua.

## 3. Alteração de origem e destino

### Origem

A origem pode ser alterada somente antes do embarque. A regra existe em três camadas:

- interface Flutter;
- Edge Function `update_ride_route`;
- RPC transacional `apply_ride_route_change_rpc`.

Uma tentativa de alteração quando a corrida já está `in_progress` é rejeitada no servidor, mesmo que um cliente antigo tente chamar a função diretamente.

### Destino

O destino pode ser alterado enquanto a corrida estiver ativa. A rota, distância, duração, preço, snapshot tarifário, revisão e versões de estado são atualizados em conjunto.

Após a aplicação:

- o cliente descarta a polyline antiga;
- uma rota nativa do motorista anterior à revisão é temporariamente ignorada;
- o motorista recebe notificação para recalcular a navegação;
- Realtime propaga a nova revisão para os participantes.

## 4. Recálculo e ajuste financeiro

A tarifa não é calculada pelo dispositivo. A Edge Function obtém uma rota Mapbox autoritativa e chama a RPC de cálculo de opções/tarifas do projeto.

### Pagamento físico

A alteração é aplicada imediatamente, e o valor final da corrida passa a refletir a nova rota.

### Pagamento online ainda não concluído

Uma cobrança pendente antiga é invalidada, a rota é atualizada e o checkout seguinte usa o novo total.

### Pagamento online com aumento

É criada uma transação separada com propósito `route_adjustment`. A rota antiga permanece ativa até o pagamento complementar ser aprovado.

Fluxo:

```text
cliente solicita alteração
→ servidor recalcula rota e tarifa
→ cria ajuste aguardando pagamento
→ cartão/PIX complementar é aprovado
→ webhook ou sincronização chama a RPC idempotente
→ nova rota é aplicada
→ motorista é notificado
```

Cancelar a tela mantém a rota atual. Se o pagamento já tiver sido aprovado quando o cancelamento chegar, o servidor conclui a aplicação em vez de cobrar e abandonar o ajuste.

### Pagamento online com redução

O servidor realiza estorno parcial na Stripe e só depois aplica a rota mais barata. O estorno usa chave de idempotência e consulta estornos anteriores para não devolver o mesmo valor duas vezes em uma repetição de rede.

### Concorrência e consistência

- só pode existir um ajuste ativo por corrida;
- chamadas repetidas retomam o mesmo ajuste;
- a RPC de aplicação é idempotente;
- a finalização da corrida é bloqueada enquanto cobrança, estorno ou aplicação estiverem pendentes;
- o valor pago líquido considera tarifa principal e ajustes;
- o repasse Stripe considera transações `ride_fare` e `route_adjustment` aprovadas ou parcialmente estornadas.

## Arquivos de produto alterados

### Client app

- `apps/client_app/lib/controllers/ride_controller.dart`
- `apps/client_app/lib/models/pickup_candidate_model.dart`
- `apps/client_app/lib/models/ride_model.dart`
- `apps/client_app/lib/models/ride_request_model.dart`
- `apps/client_app/lib/services/location_service.dart`
- `apps/client_app/lib/services/ride_service.dart`
- `apps/client_app/lib/views/home/client_home_page.dart`
- `apps/client_app/lib/views/home/ride_route_change_page.dart`
- `apps/client_app/lib/widgets/app_map_view.dart`
- `apps/client_app/lib/widgets/map_models.dart`
- `apps/client_app/lib/widgets/mapbox_app_map_view.dart`
- `apps/client_app/lib/widgets/trip_planner_sheet.dart`

### Supabase

- `supabase/migrations/036_hotfix_10_40_35_client_route_editing_pickup_candidates.sql`
- `supabase/functions/update_ride_route/index.ts`
- `supabase/functions/route_directions/index.ts`
- `supabase/functions/create_payment_checkout/index.ts`
- `supabase/functions/stripe_payment_webhook/index.ts`
- `supabase/functions/_shared/stripe_connect.ts`

## Escopo preservado

Não foram alterados:

- `apps/driver_app`;
- autenticação;
- modalidades e configuração tarifária existentes;
- fluxo de aceite, início ou cancelamento da corrida, exceto a proteção contra finalizar durante ajuste financeiro;
- Mapbox Navigation do motorista;
- Hotfix 10.40.34 de fluidez do cliente.

## Resultado das validações neste ambiente

- verificação estrutural do Hotfix 10.40.35: **66/66 aprovada**;
- regressão 10.40.31: **52 verificações aprovadas**;
- regressão 10.40.32: **39 verificações aprovadas**;
- regressão 10.40.33: **45 verificações aprovadas**;
- regressão 10.40.34: **49/49 aprovada**;
- transpilação TypeScript das cinco funções/arquivos alterados: **aprovada**;
- `git diff --check`: **aprovado**;
- patch aplicado sobre uma cópia limpa do Hotfix 10.40.34: **27 arquivos com conteúdo idêntico**;
- `flutter analyze`: não executado, pois `flutter` não está instalado neste ambiente (`EXIT_CODE=127`);
- `:app:compileDebugKotlin`: não concluído, pois o Gradle Wrapper tentou baixar o Gradle 8.13 e o ambiente não resolveu `services.gradle.org` (`EXIT_CODE=1`).

Os logs completos estão em `artifacts/validation/hotfix_10_40_35/`.

## Deploy

A ordem é obrigatória:

```powershell
npx supabase db push

npx supabase functions deploy route_directions
npx supabase functions deploy update_ride_route
npx supabase functions deploy create_payment_checkout
npx supabase functions deploy stripe_payment_webhook
```

A função compartilhada `stripe_connect.ts` é incluída automaticamente no bundle das funções que a importam. Caso exista uma Edge Function separada de finalização/repasse no ambiente implantado que importe esse arquivo, publique-a também conforme o fluxo de deploy do projeto.

Depois recompile o cliente:

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter analyze
flutter run
```

Não é necessário recompilar o `driver_app` para aplicar a interface, mas o motorista deve estar numa versão que receba atualização de rota/notificação e faça reroute.

## Matriz de teste manual

### Localização rápida

1. Abra o planejador e toque no ícone da origem.
2. Confirme que apenas a origem recebe a localização atual.
3. Toque no ícone do destino sem focar o campo antes.
4. Confirme que apenas o destino é alterado.
5. Negue a permissão e valide a mensagem de erro existente.

### Pontos de embarque

1. Selecione origem, destino e modalidade.
2. Confirme que aparecem até três pontos numerados na rua.
3. Toque em cada marcador e valide a atualização de rota/preço.
4. Toque longe dos marcadores e confirme que nenhum ponto arbitrário é aceito.
5. Cancele a seleção e confirme a restauração da origem anterior.
6. Confirme um ponto e valide que a corrida utiliza exatamente essa coordenada.

### Alteração antes do embarque

1. Aceite uma corrida e mantenha o estado `driver_arriving`.
2. Altere a origem e confira nova distância, duração e preço.
3. Valide a nova rota no cliente e o reroute no motorista.
4. Inicie a corrida e tente alterar a origem; a ação deve desaparecer e o servidor deve rejeitar chamadas antigas.

### Alteração do destino

1. Altere para um destino mais distante com pagamento físico.
2. Confirme aplicação imediata e valor final atualizado.
3. Repita com cartão online e valide cobrança complementar antes da troca da rota.
4. Repita com PIX e valide aprovação assíncrona.
5. Escolha um destino mais próximo e valide estorno parcial antes da aplicação.
6. Mate o app durante pagamento/estorno e reabra; a operação deve retomar o mesmo ajuste.
7. Envie a mesma ação duas vezes e confirme que não há cobrança ou estorno duplicado.
8. Tente finalizar a corrida durante um ajuste pendente; o servidor deve bloquear até a resolução.
9. Force reroute após a alteração e valide que o cliente não reaproveita a polyline antiga.

### Background e Realtime

1. Deixe o cliente em background durante a aprovação do ajuste.
2. Retorne e confirme nova revisão, preço e rota.
3. Valide que o motorista recebeu a alteração apenas depois da aplicação financeira.
