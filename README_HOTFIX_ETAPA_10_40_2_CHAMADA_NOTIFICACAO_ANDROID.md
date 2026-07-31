# RiderX — Hotfix 10.40.2

## Chamada de corrida como notificação do aparelho

A oferta do motorista agora é uma notificação Android **heads-up de prioridade alta**, exibida por cima do aplicativo que estiver sendo utilizado. Ela continua disponível na central de notificações e possui as ações:

- **Aceitar** — abre o Rider X, confirma a oferta no servidor e aceita somente se ela ainda estiver válida;
- **Recusar** — abre o Rider X e rejeita a oferta correspondente;
- toque no corpo — abre diretamente a tela da chamada.

A notificação é criada por código Android nativo antes de depender da renderização do Flutter. Isso cobre:

- Rider X em primeiro plano;
- Rider X em segundo plano;
- motorista utilizando outro aplicativo;
- tela bloqueada, conforme as configurações de privacidade do aparelho;
- processo do app encerrado pelo sistema, desde que o usuário não tenha usado **Forçar parada**.

O hotfix não usa janela sobreposta nem `SYSTEM_ALERT_WINDOW`. Também não usa `USE_FULL_SCREEN_INTENT`, reservado pelo Android/Google Play a aplicativos cuja função principal seja chamada telefônica ou alarme. O comportamento correto para o Rider X é a notificação heads-up de máxima importância.

## Correção do erro Kotlin

O erro:

```text
Redeclaration: class MainActivity
```

acontecia porque a extração de um ZIP por cima da etapa anterior não excluía estas Activities antigas:

```text
android/app/src/main/kotlin/com/example/uber_driver_app/MainActivity.kt
android/app/src/main/kotlin/io/ridex/uber_driver_app/MainActivity.kt
```

A primeira declarava internamente o package novo `com.insiders.riderxdriver`, portanto entrava em conflito com a `MainActivity` correta. Os demais erros de `startNativeNavigation`, `numberArgument` e `pendingNavigationResult` eram erros em cascata causados pela redeclaração.

O Hotfix 10.40.2 aplica três proteções:

1. o ZIP completo contém somente a Activity correta;
2. o Gradle exclui e remove diretórios antigos antes da compilação;
3. o script do hotfix também remove as pastas legadas antes de executar o Flutter.

## Versão

```text
Motorista: 1.0.18+34
```

## Aplicação recomendada

Extraia o ZIP completo em uma pasta nova. Para corrigir a pasta atual sem recriá-la, extraia o patch e execute na raiz:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_2_ride_call_notification.ps1 `
  -Action run
```

O script executa:

- remoção das Activities antigas;
- parada do Gradle;
- limpeza de `.dart_tool`, `build` e caches Android do projeto;
- `fvm flutter clean`;
- `fvm flutter pub get`;
- `fvm flutter run`.

## Erro `Invalid kernel binary format version`

Primeiro execute:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\repair_fvm_kernel_cache.ps1
```

Caso a mensagem continue, reinstale apenas o executável global do FVM usando o Dart atual:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\repair_fvm_kernel_cache.ps1 `
  -ReinstallGlobalFvm
```

## Publicar o push atualizado

A oferta passou a ser enviada como FCM `data-only` de prioridade alta no Android. Publique as funções que empacotam esse `_shared/push.ts`:

```powershell
npx supabase functions deploy request_ride
npx supabase functions deploy test_push
```

Não há migration e não é necessário executar `supabase db push`.

## Gerar APK debug

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_2_ride_call_notification.ps1 `
  -Action apk-debug
```

## Validar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\verify_hotfix_10_40_2.ps1
```

Para incluir `flutter analyze` e os testes:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\verify_hotfix_10_40_2.ps1 `
  -RunFlutter
```

## Teste funcional

1. Entre no app Motorista e fique online.
2. Autorize notificações quando solicitado.
3. Abra outro aplicativo.
4. Solicite uma corrida pelo Cliente.
5. Confirme que a chamada aparece no topo do aparelho.
6. Teste **Aceitar**, **Recusar** e o toque no corpo da notificação.
7. Em Configurações do Android, confirme que o canal **Chamadas de corrida** permite notificações pop-up e som.
