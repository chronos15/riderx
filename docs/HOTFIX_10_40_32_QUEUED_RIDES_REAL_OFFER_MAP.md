# RiderX Hotfix 10.40.32 — mapa real da chamada e próxima corrida

## Objetivo

Este hotfix mantém o fluxo Mapbox oficial e sem rastro do 10.40.31 e corrige três pontos operacionais:

1. a chamada recebida passa a usar mapa Mapbox real, com rota viária `motorista → embarque → destino`;
2. o aceite pela ação da notificação deixa de depender da tela ou de uma nova leitura de GPS;
3. um motorista com corrida A pode reservar exatamente uma corrida B, sem interromper A.

## Modelo de fila

O motorista pode ter, no máximo:

- uma corrida ativa em `accepted`, `driver_arriving`, `driver_arrived` ou `in_progress`;
- uma corrida futura em `queued`.

A corrida B é calculada usando o destino de A como ponto de despacho. Ao concluir/cancelar A, B é promovida atomicamente para `driver_arriving`. Uma segunda corrida futura é recusada pelo banco, mesmo com dois toques ou dois aparelhos.

Para pagamentos físicos, B só é promovida depois da confirmação do recebimento de A. Para pagamentos online já confirmados, a promoção ocorre na finalização.

## Aceite pela notificação

A RPC `accept_driver_offer_rpc` bloqueia motorista, oferta, solicitação e fila na mesma transação. Ela é idempotente: se a resposta HTTP for perdida ou a ação for tocada duas vezes, devolve a corrida já criada em vez de criar outra.

O aplicativo:

- restaura a ação após a sessão do Supabase ficar disponível;
- aceita diretamente pelo `ride_offer_id`, antes de reler tela, oferta ou GPS;
- usa o GPS mais recente apenas como melhoria, sem bloquear o aceite;
- aplica timeout e reconcilia o estado pelo banco, evitando “sincronizando” infinito.

## Mapa da chamada

A tela da chamada livre usa `AppMapView`/Mapbox e duas rotas reais da Edge Function `route_directions`:

- motorista até a origem;
- origem até o destino.

Os trechos são concatenados sem linha reta local. Se a rota viária não estiver disponível, a UI informa a indisponibilidade em vez de desenhar uma geometria falsa.

Durante uma corrida A, a chamada B aparece em card compacto sobre a navegação para não desmontar a Activity/PlatformView Mapbox que está guiando A.

## Acompanhamento do cliente B

Enquanto B está em `queued`, o cliente recebe:

- posição atual do motorista;
- estado e coordenadas estritamente necessárias da corrida A;
- trecho ainda não percorrido da polyline selecionada pela navegação nativa de A, inclusive após reroute;
- trechos Mapbox restantes até o embarque de B.

O destino de A é exibido como um quadrado intermediário. Nenhum nome, telefone, perfil ou outro dado do cliente A é retornado para B. O card e o acompanhamento persistente do sistema também reconhecem `queued`, mostrando motorista, veículo, distância e tempo total até B.

Composição da rota:

- antes do embarque em A: `motorista → origem A → destino A (quadrado) → origem B`;
- durante A: `motorista → destino A (quadrado) → origem B`.

## Cancelamento e promoção

- B pode ser cancelada ainda em `queued`, sem taxa e sem falso evento de promoção.
- Cancelar B não afeta A.
- Cancelar A promove B e mantém o motorista online.
- A promoção dispara Realtime e push para o cliente B.
- A promoção após pagamento físico também é notificada.

## Deploy

Na raiz do projeto:

```powershell
npx supabase db push
npx supabase functions deploy request_ride
npx supabase functions deploy accept_ride
npx supabase functions deploy finish_ride
npx supabase functions deploy cancel_ride
npx supabase functions deploy confirm_cash_payment
npx supabase functions deploy confirm_driver_payment
```

Depois, recompilar os dois aplicativos porque há mudanças Flutter e Kotlin:

```powershell
cd apps\driver_app
flutter clean
flutter pub get
flutter run

cd ..\client_app
flutter clean
flutter pub get
flutter run
```

## Matriz mínima de teste

1. Motorista livre recebe chamada: mapa mostra motorista, origem, destino e polyline viária completa.
2. Aceite pelo botão da notificação com app fechado: corrida entra em `driver_arriving` sem loading infinito.
3. Toque duplo no aceite: apenas uma corrida é criada.
4. Durante A, solicitar B perto do destino de A: motorista recebe a oferta.
5. Aceitar B: A continua ativa e B fica `queued`.
6. Tentar aceitar C: servidor bloqueia porque B já ocupa a única vaga futura.
7. Cliente B vê A até o quadrado e depois a rota até seu embarque.
8. Reroute em A: a polyline do cliente B é atualizada no próximo ciclo de sincronização.
9. Finalizar A online: B é promovida imediatamente.
10. Finalizar A física: B aguarda confirmação do recebimento e só então é promovida.
11. Cancelar B: A continua normal e o motorista pode receber outra oferta.
12. Cancelar A com B reservada: B é promovida e o motorista permanece online.
