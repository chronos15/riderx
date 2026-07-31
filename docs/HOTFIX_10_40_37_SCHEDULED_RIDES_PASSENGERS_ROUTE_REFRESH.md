# RiderX Hotfix 10.40.37

## Escopo

Este hotfix corrige a polyline do cliente após alteração de destino e adiciona:

- agendamento por data e hora na opção **Ir agora**;
- confirmação obrigatória por notificação 15 minutos antes;
- início automático do matching no horário, após confirmação;
- cancelamento/estorno seguro ao responder **Não**;
- passageiros salvos em **Para mim**, com nome e telefone;
- nome do passageiro escolhido na chamada recebida pelo motorista.

## Diagnóstico da polyline

O destino e o marcador eram atualizados, mas o tracking ainda podia manter a geometria anterior por dois motivos:

1. `get_my_active_ride_rpc` podia ser relido antes de todos os consumidores refletirem a nova revisão;
2. a rota compartilhada pelo motorista era aceita pela revisão/data, sem validar geometricamente se o último ponto correspondia ao novo destino.

A correção agora:

- aplica em memória as coordenadas devolvidas por `ride_route_changes`;
- incrementa a revisão visual imediatamente;
- decodifica a `route_geometry` Mapbox retornada pelo servidor;
- recorta a geometria a partir da posição atual do motorista quando ele está sobre a nova rota;
- rejeita qualquer rota compartilhada cujo endpoint não esteja próximo do destino atual;
- solicita uma rota motorista → novo destino imediatamente, sem aguardar o próximo reroute do app motorista.

## Agendamento

### Fluxo

1. Em **Planeje sua viagem**, toque em **Ir agora**.
2. Escolha data e hora, com mínimo de 20 minutos e máximo de 90 dias.
3. A solicitação é gravada como `scheduled`; nenhuma oferta fica disponível antes do horário.
4. Quinze minutos antes, `process_scheduled_rides` envia uma notificação data-only com ações **Sim** e **Não**.
5. **Sim** confirma a agenda.
6. **Não** cancela a agenda e:
   - estorna integralmente pagamento aprovado;
   - cancela um PaymentIntent ainda pendente;
   - marca a transação pendente como cancelada.
7. No horário, somente agendas confirmadas e com pagamento online aprovado entram em `searching` e criam ofertas.
8. Se a confirmação não for respondida, o matching não começa. A agenda permanece aguardando confirmação.

### Processador obrigatório

A Edge Function `process_scheduled_rides` precisa rodar a cada minuto. Ela é protegida por `SCHEDULE_CRON_SECRET` e deve ser publicada com `--no-verify-jwt`.

Depois do deploy, configure o cron usando:

`supabase/snippets/038_schedule_processor_cron.sql.example`

O arquivo usa `pg_cron`, `pg_net` e Vault; substitua `<PROJECT_REF>` e `<SCHEDULE_CRON_SECRET>`.

## Passageiros salvos

A opção **Para mim** abre um bottom sheet com:

- **Para mim**, usando o perfil do titular;
- lista de passageiros salvos;
- botão de adicionar;
- nome e telefone;
- exclusão individual.

Os registros ficam em `saved_ride_passengers`, com RLS por usuário. O telefone é normalizado para impedir duplicidade. A viagem guarda uma cópia do nome/telefone, portanto excluir o contato depois não altera corridas antigas.

Na oferta do motorista, somente o nome é destacado. O telefone não é exibido na chamada.

## Arquivos de produto alterados

### Cliente

- `apps/client_app/lib/app.dart`
- `apps/client_app/lib/controllers/ride_controller.dart`
- `apps/client_app/lib/main.dart`
- `apps/client_app/lib/models/ride_model.dart`
- `apps/client_app/lib/models/ride_request_model.dart`
- `apps/client_app/lib/models/saved_passenger_model.dart`
- `apps/client_app/lib/services/notification_service.dart`
- `apps/client_app/lib/services/ride_service.dart`
- `apps/client_app/lib/views/home/client_home_page.dart`
- `apps/client_app/lib/views/home/ride_route_change_page.dart`
- `apps/client_app/lib/widgets/trip_planner_sheet.dart`

### Motorista

- `apps/driver_app/lib/controllers/driver_controller.dart`
- `apps/driver_app/lib/services/notification_service.dart`
- `apps/driver_app/lib/views/home/driver_operation_page.dart`
- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXFreeDriveActivity.kt`
- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXRideOfferNotification.kt`

### Supabase

- `supabase/migrations/038_hotfix_10_40_37_scheduled_rides_passengers_route_refresh.sql`
- `supabase/functions/_shared/push.ts`
- `supabase/functions/request_ride/index.ts`
- `supabase/functions/respond_scheduled_ride/index.ts`
- `supabase/functions/process_scheduled_rides/index.ts`
- `supabase/snippets/038_schedule_processor_cron.sql.example`

## Deploy

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\deploy_hotfix_10_40_37.ps1 `
  -ScheduleCronSecret "COLOQUE_UM_SECRET_FORTE"
```

Ou manualmente:

```powershell
npx supabase db push
npx supabase secrets set SCHEDULE_CRON_SECRET="COLOQUE_UM_SECRET_FORTE"
npx supabase functions deploy request_ride
npx supabase functions deploy respond_scheduled_ride
npx supabase functions deploy process_scheduled_rides --no-verify-jwt
```

Depois execute o exemplo de cron no SQL Editor e recompile os dois apps, pois o cliente e o motorista foram alterados.

## Testes

### Polyline

1. Inicie uma corrida e embarque.
2. Altere o destino para outra rua.
3. Confirme que o ícone e a polyline mudam imediatamente.
4. Confirme que o último ponto da polyline coincide com o novo destino.
5. Repita com o motorista fora da geometria antiga e durante um reroute.

### Agenda

1. Agende para pelo menos 20 minutos à frente.
2. Confirme que nenhuma oferta chega ao motorista antes do horário.
3. Execute o processador no intervalo de 15 minutos e confira **Sim/Não**.
4. Toque **Não** com pagamento físico, online pendente e online aprovado.
5. Toque **Sim** e confirme que a busca começa no horário.
6. Não responda e confirme que o matching permanece bloqueado.
7. Teste app cliente em foreground, background e encerrado.

### Passageiro

1. Abra **Para mim**.
2. Adicione nome/telefone, feche e abra novamente.
3. Selecione o passageiro e solicite/agende a corrida.
4. Confirme o nome no card Flutter, Free Drive e notificação do motorista.
5. Exclua o contato e confira que desaparece da lista.

## Resultados executados neste ambiente

- `scripts/verify_hotfix_10_40_37.py`: **74/74**.
- Hotfixes 10.40.31, 10.40.32 e 10.40.33: aprovados integralmente.
- Verificadores 10.40.34–10.40.36 preservaram todas as regras funcionais; apenas a regra antiga “driver_app não alterado” falha de forma esperada, porque este hotfix precisa mostrar o passageiro ao motorista.
- TypeScript: nenhuma inconsistência além dos módulos remotos/Deno indisponíveis no `tsc` local sem resolução de imports.
- Parser Kotlin: nenhum erro de sintaxe; referências Android/Mapbox ficam irresolvidas fora do classpath Android.
- `flutter analyze`: não executado, pois `flutter` não está instalado neste ambiente (`exit 127`).
- Gradle/Kotlin Android completo: não executado; o Wrapper tentou baixar Gradle 8.13 e falhou por `UnknownHostException: services.gradle.org`.
