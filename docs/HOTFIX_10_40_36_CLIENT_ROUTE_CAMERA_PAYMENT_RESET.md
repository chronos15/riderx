# RiderX Hotfix 10.40.36

## Base

Este hotfix deve ser aplicado sobre o **Hotfix 10.40.35**.

## Diagnóstico

### Polyline antiga depois de mudar o destino

O cliente recarregava `ride_requests` e `rides`, mas o pipeline de tracking usava
principalmente a troca de fase da corrida para decidir se precisava descartar a
geometria atual. Quando a fase permanecia igual, uma nova `route_revision` ou um
novo destino podia chegar sem invalidar imediatamente a polyline antiga. O mapa
continuava usando a geometria anterior até a navegação do motorista publicar um
novo reroute.

A correção compara:

- `ride_requests.route_revision`;
- `rides.route_revision`;
- coordenadas atuais da origem;
- coordenadas atuais do destino.

Qualquer mudança invalida a geometria anterior e força um novo cálculo. A chave
de tracking também contém a revisão e a coordenada-alvo, impedindo que uma
resposta antiga substitua a rota nova.

### Zoom total em “Onde o motorista deve parar”

O mesmo evento que atualizava a rota/estimativa podia executar o enquadramento de
toda a polyline. A seleção de embarque agora possui um comando de câmera próprio:

- foco no candidato selecionado;
- zoom de rua `17.45`;
- seleção pela lista ou pelo mapa incrementa uma revisão de câmera;
- o foco tem precedência sobre qualquer `fit route`.

### Recentragem automática

O mapa Android nativo da corrida já mantinha a câmera manual. O fallback Mapbox
Flutter ainda podia reenquadrar quando a rota mudava. Agora ambos obedecem à
mesma regra:

- posição Realtime movimenta somente o puck;
- rota nova redesenha somente a polyline;
- gesto do passageiro marca a câmera como destacada;
- o botão de localização aparece após esse gesto;
- somente o botão executa a recentralização.

### Troca de pagamento durante a busca

Antes, a troca era permitida apenas em `awaiting_payment`. Agora também é aceita
em `searching`, desde que ainda não exista uma linha em `rides`.

A operação é protegida por duas RPCs de `service_role`:

1. `prepare_pending_ride_payment_change_rpc`
   - bloqueia a solicitação com `FOR UPDATE`;
   - confirma que nenhum motorista aceitou;
   - expira ofertas pendentes;
   - pausa o matching em `awaiting_payment`.

2. `change_pending_ride_payment_rpc`
   - valida a nova combinação;
   - impede substituição de saldo aprovado;
   - cancela tentativa não liquidada;
   - reinicia o matching para pagamento físico;
   - mantém `awaiting_payment` para novo pagamento online.

Quando o pagamento online anterior já foi aprovado, a Edge Function solicita um
estorno integral antes de trocar a forma. Em caso de falha financeira, a corrida
permanece pausada; ela não volta ao matching em estado inconsistente.

### “Nova corrida” reaproveitando dados

O botão agora executa um reset coordenado:

- limpa `RideController`;
- limpa origem, destino, rota e seleção do `MapController`;
- limpa os dois `TextEditingController`;
- remove pontos de embarque anteriores;
- limpa estado provisório da categoria e da câmera;
- recarrega a forma padrão de pagamento;
- abre **Planeje sua viagem** com foco inicial na origem e campos vazios.

## Arquivos de produto alterados

```text
apps/client_app/lib/controllers/map_controller.dart
apps/client_app/lib/controllers/ride_controller.dart
apps/client_app/lib/views/home/client_home_page.dart
apps/client_app/lib/views/home/payment_receipt_page.dart
apps/client_app/lib/widgets/app_map_view.dart
apps/client_app/lib/widgets/mapbox_app_map_view.dart
apps/client_app/lib/widgets/trip_planner_sheet.dart
supabase/functions/create_payment_checkout/index.ts
supabase/migrations/037_hotfix_10_40_36_client_map_payment_reset.sql
```

O `driver_app` não foi alterado.

## Deploy

Na raiz do projeto:

```powershell
npx supabase db push
npx supabase functions deploy create_payment_checkout
```

Depois recompile o cliente:

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter analyze
flutter run
```

Também é possível usar:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\deploy_hotfix_10_40_36.ps1 `
  -RunClient
```

## Testes obrigatórios

### Destino e polyline

1. Solicite uma corrida e aceite no motorista.
2. No cliente, altere o destino antes e durante a viagem.
3. Confirme que a polyline antiga desaparece assim que a alteração é aplicada.
4. Confirme que o próximo reroute do motorista não restaura a geometria antiga.
5. Repita com aumento, redução e pagamento físico.

### Ponto de embarque

1. Preencha origem e destino e escolha a modalidade.
2. Abra “Onde o motorista deve parar”.
3. Confirme que o mapa abre perto do primeiro ponto, sem mostrar a viagem inteira.
4. Toque nas opções 1, 2 e 3 da lista.
5. Confirme que cada toque centraliza o ponto correspondente em zoom de rua.
6. Arraste o mapa e confirme que aparece o botão de recentralização.

### Câmera manual

1. Durante a busca e durante a corrida, arraste e dê zoom no mapa.
2. Aguarde várias posições Realtime e um reroute.
3. Confirme que a câmera não volta sozinha.
4. Toque no botão de localização e confirme a recentralização.

### Troca de pagamento

Teste antes de qualquer aceite:

- físico → físico;
- físico → PIX online;
- físico → cartão online;
- PIX online pendente → físico;
- cartão online pendente → PIX;
- online aprovado → físico;
- online aprovado → outro online;
- dois toques rápidos em confirmar;
- motorista tentando aceitar durante a troca.

Confirme que depois de um aceite a alteração é rejeitada.

### Nova corrida

1. Termine ou cancele uma corrida.
2. Toque em “Nova corrida”.
3. Confirme que abre “Planeje sua viagem”.
4. Confirme que origem e destino estão vazios.
5. Confirme que não restaram rota, categoria provisória ou ponto de embarque.

## Validações deste ambiente

- Hotfix 10.40.31: 52 verificações aprovadas.
- Hotfix 10.40.32: 39 verificações aprovadas.
- Hotfix 10.40.33: 45 verificações aprovadas.
- Hotfix 10.40.34: 49/49 verificações aprovadas.
- Hotfix 10.40.35: 66/66 verificações aprovadas.
- Hotfix 10.40.36: 56/56 verificações aprovadas.
- TypeScript alterado: transpilação sem erros sintáticos.
- `flutter analyze`: não executado; `flutter` não está instalado neste ambiente.
- Gradle/Kotlin Android: o wrapper não conseguiu baixar o Gradle 8.13 por
  `UnknownHostException: services.gradle.org`. Nenhum Kotlin foi alterado neste
  hotfix.
