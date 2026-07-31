# Relatório de validação — Mapbox Native Android Hotfix 10.39

## Escopo validado

A alteração foi limitada ao app Motorista, especificamente à ponte Flutter ↔
Android, tela nativa de navegação, dependências e recursos Android. Os diretórios
`apps/client_app`, `apps/admin_panel` e `supabase` foram comparados byte a byte
com o Hotfix 10.38 e permaneceram idênticos.

## Verificações concluídas

- 12 arquivos XML Android analisados com parser XML, sem erro estrutural;
- 7 arquivos Kotlin, Dart e Gradle Kotlin DSL alterados verificados quanto a
  delimitadores e estrutura lexical;
- `pubspec.yaml` carregado como YAML válido;
- canal `riderx/mapbox_native_navigation` conferido nos lados Flutter e Android;
- `RiderXNavigationActivity` conferida no Manifest;
- módulos Mapbox Navigation `3.27.0` e `mapbox_maps_flutter 2.27.0` alinhados na
  mesma subversão;
- presença das integrações de `enhancedLocation`, `NavigationCamera`,
  `RoutesObserver`, `RouteProgressObserver`, reroute, voz, manobras, limite de
  velocidade e seleção de rotas alternativas;
- validação de faixa das coordenadas e normalização do bearing antes da
  solicitação de rota;
- 22 arquivos alterados ou adicionados, todos limitados ao app Motorista,
  documentação e script de configuração;
- token público `pk.*` presente no recurso Android;
- varredura por token secreto real `sk.*`, sem credenciais encontradas no
  projeto;
- script de configuração grava os tokens secretos somente no
  `gradle.properties` global do usuário.

## Comportamentos implementados

- navegação usando GPS e map matching do SDK nativo;
- seta oficial orientada pelo bearing aprimorado;
- posição enviada pelo Flutter usada somente como fallback inicial após 5 s;
- câmera nativa NAV/TOP;
- câmera 2D/3D;
- rota principal, alternativas e troca por toque;
- recálculo automático gerenciado pelo Navigation SDK;
- banner de manobra, voz pt-BR, ETA e limite de velocidade;
- tema diurno/noturno recebido do Flutter;
- retorno à tela da corrida sem alterar os estados de negócio.

## Limitação da validação neste ambiente

Não foi possível executar `flutter analyze`, Gradle ou gerar APK porque este
ambiente não possui o SDK Flutter/Android configurado e não recebeu o token
secreto Mapbox `sk.*` com `Downloads:Read`. Esse token é obrigatório para o
Gradle baixar os artefatos privados do Navigation SDK e não pode ser embutido na
entrega.

O comando `kotlinc` isolado também não possui o classpath Android/Flutter/Mapbox;
por isso ele foi utilizado apenas como verificação lexical auxiliar, não como
compilação do aplicativo.

## Validação local obrigatória

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\configure_mapbox_native_android.ps1 `
  -DownloadsToken "sk.SEUTOKEN"

cd apps\driver_app
flutter clean
flutter pub get
flutter analyze
flutter run
```

## Roteiro de teste em aparelho Android

1. Aceitar uma corrida e abrir **Navegar**.
2. Selecionar **Mapbox Navigation nativo**.
3. Confirmar que a seta aponta para o sentido de deslocamento.
4. Alternar NAV/TOP e 2D/3D.
5. Sair propositalmente da rota e confirmar o recálculo automático.
6. Quando houver alternativa, tocar na linha ou na etiqueta de ETA e confirmar
   que ela vira a principal.
7. Alternar tema claro/escuro antes de abrir a navegação.
8. Fechar a navegação e confirmar o retorno à corrida sem perda de estado.
