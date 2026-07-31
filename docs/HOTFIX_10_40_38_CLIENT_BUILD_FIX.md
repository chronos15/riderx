# RiderX Hotfix 10.40.38 — Client build fix

## Diagnóstico

O Hotfix 10.40.37 adicionou agendamentos e passageiros, mas durante o merge do `RideController` o bloco de categorias e configuração operacional herdado do 10.40.36 foi removido. As referências permaneceram no arquivo, causando métodos indefinidos durante `compileFlutterBuildDebug`.

Também havia um `const FractionallySizedBox` envolvendo `_ActiveRideDetailsSheet(onNewRide: _startNewRide)`. Como `_startNewRide` é um callback de instância, a expressão não pode ser constante.

## Correções

- Restaurados `loadCategoryOptions` e `clearCategoryOptions`.
- Restaurados `loadOperationConfig`, `_applyOperationConfig`, `_configInt` e `_configNum`.
- Restaurados `_ensureFareSubscription` e `_scheduleFareOptionsReload` para preservar atualização Realtime das tarifas.
- Removido apenas o `const` inválido do `FractionallySizedBox` do detalhe da corrida.
- Nenhuma alteração em banco, Edge Functions, pagamentos, navegação ou app motorista.

## Arquivos de produto alterados

- `apps/client_app/lib/controllers/ride_controller.dart`
- `apps/client_app/lib/views/home/client_home_page.dart`

## Aplicação

Extraia o ZIP incremental sobre o Hotfix 10.40.37 e execute:

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter analyze
flutter run
```

Não execute `supabase db push` e não publique Edge Functions.

## Validação neste ambiente

- `scripts/verify_hotfix_10_40_37.py`: 74/74.
- `scripts/verify_hotfix_10_40_38.py`: aprovado.
- Verificação de métodos privados repetidamente chamados sem declaração: nenhum encontrado.
- `flutter analyze` e build Flutter não puderam ser executados porque o SDK Flutter não existe neste ambiente.
