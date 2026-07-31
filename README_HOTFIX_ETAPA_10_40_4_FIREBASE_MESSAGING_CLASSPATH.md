# RiderX — Hotfix 10.40.4

## Correção do classpath nativo do Firebase Messaging

O Hotfix 10.40.2 adicionou um `FirebaseMessagingService` Kotlin para mostrar a chamada de corrida como notificação Android heads-up mesmo com outro aplicativo aberto.

O serviço importa diretamente:

```kotlin
import com.google.firebase.messaging.RemoteMessage
```

A dependência Dart `firebase_messaging` instala o plugin FlutterFire, mas o código Kotlin escrito no módulo `android/app` precisa declarar explicitamente o SDK Android do Firebase no próprio classpath de compilação. Sem isso, o compilador não encontra `RemoteMessage` nem o supertipo `FirebaseMessagingService`.

O Hotfix 10.40.4 adiciona ao `android/app/build.gradle.kts`:

```kotlin
implementation(platform("com.google.firebase:firebase-bom:34.16.0"))
implementation("com.google.firebase:firebase-messaging")
```

É usado o módulo principal `firebase-messaging`, e não `firebase-messaging-ktx`.

## Versão

```text
Motorista: 1.0.20+36
```

## Executar

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_4_firebase_messaging.ps1 `
  -Action run
```

O script encerra o daemon Gradle, remove caches locais do app, executa `fvm flutter clean`, `pub get` e inicia o aplicativo.

## APK debug

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_4_firebase_messaging.ps1 `
  -Action apk-debug
```

## Observações sobre os avisos

Os avisos de SDK XML versão 4 e `source/target value 8` não causam esta falha. Eles vêm de ferramentas/dependências Android em versões diferentes e podem ser tratados separadamente. O bloqueio atual era a ausência de `firebase-messaging` no classpath do módulo app.

Não há migration nem Edge Function alterada neste hotfix.
