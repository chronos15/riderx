# RiderX Hotfix 10.40.33 — GPS obrigatório, chamada no Free Drive, câmera e puck

## Escopo

Este hotfix é incremental sobre o 10.40.32 e altera somente o app do motorista.
Não modifica migrations, Edge Functions, regras de fila, pagamento ou o fluxo oficial de reroute.

## 1. Localização obrigatória

- O app verifica serviço de localização e permissão antes de construir a navegação, restaurar corrida ou abrir a Home.
- Com o serviço desligado, é exibida uma tela bloqueante e não dispensável que abre as configurações do Android.
- A mudança de estado do GPS é observada durante todo o uso. Se o motorista desligar a localização, o app interrompe a tela operacional até o GPS voltar.
- `setOnline(true)` possui uma segunda barreira no controller e não aceita localização em cache quando o serviço está desligado.
- O Free Drive nativo também para a `TripSession` e mostra um diálogo não cancelável se o GPS for desligado.

## 2. Chamada visível sobre o Free Drive

O Free Drive usa uma Activity Android separada e fica acima da Activity Flutter. Por isso o modal Flutter podia ser atualizado corretamente, mas permanecer invisível atrás do mapa.

A correção usa duas fontes redundantes:

1. o FCM nativo envia um broadcast restrito ao pacote;
2. a oferta recebida por Supabase Realtime é encaminhada por MethodChannel para o mesmo broadcast.

A Activity do Free Drive exibe uma chamada nativa sobre o mapa com `Recusar`, `Ver rota` e `Aceitar`. Ao escolher uma ação, o Free Drive fecha e entrega `ride_offer_id`, `ride_request_id` e a ação para o fluxo idempotente já existente no Flutter.

O mesmo `ride_offer_id` não abre dois diálogos quando FCM e Realtime chegam juntos.

## 3. Câmera FOLLOWING nas curvas

A NavigationCamera pode entrar brevemente em `IDLE` ou `OVERVIEW` durante o reenquadramento de manobras. Agora o estado é monitorado e, enquanto o motorista não tiver arrastado o mapa manualmente, a câmera é devolvida para `FOLLOWING` sem animação longa.

A recuperação é limitada por debounce e ocorre após atualizações de localização, progresso da rota e mudanças de estado da câmera. O botão de recentralização e o gesto manual continuam respeitados.

## 4. Polyline abaixo do puck

A RouteLine oficial passa a usar a camada do indicador de localização como âncora de ordenação. Após inicializar ou redesenhar a rota, as camadas oficiais de rota são movidas para imediatamente abaixo do puck.

As camadas personalizadas `riderx-native-route-base`, `riderx-native-route-remaining` e de origem já mantinham esse reforço; o hotfix completa o comportamento para a RouteLine oficial usada no modo normal.

## Aplicação

Não há deploy de Supabase neste hotfix.

```powershell
cd apps\driver_app
flutter clean
flutter pub get
flutter run
```

Para gerar APK:

```powershell
flutter build apk --release
```

## Matriz mínima de teste

1. Abrir o app com GPS desligado: a Home não deve aparecer.
2. Ativar o GPS e voltar: o app deve liberar o fluxo automaticamente.
3. Tentar ficar online e desligar o GPS antes da confirmação: o motorista não deve ficar online.
4. Restaurar uma corrida ativa com GPS desligado: a navegação não deve ser construída até ativar o GPS.
5. Abrir Free Drive, desligar GPS: TripSession deve parar e o diálogo obrigatório deve aparecer.
6. No Free Drive, disparar oferta: chamada deve aparecer sobre o mapa.
7. Enviar a mesma oferta via FCM e Realtime: apenas um diálogo deve ficar visível.
8. Em navegação, aproximar-se de curvas sucessivas: câmera deve permanecer/reentrar em FOLLOWING sem aguardar o fim da curva.
9. Arrastar o mapa manualmente: a recuperação automática não deve contrariar o gesto.
10. No modo normal, conferir que a polyline passa visualmente por baixo do puck.
