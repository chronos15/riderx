# Hotfix Etapa 6.9 — Tipo do preço

Corrige a falha de compilação no `client_home_page.dart` causada pela passagem de um valor `num?` para o parâmetro `double?` de `_RouteSummary`.

Alteração aplicada:

```dart
final double? price =
    (request?.estimatedPrice ?? currentRide?.finalPrice)?.toDouble();
```

Após substituir os arquivos, execute:

```bash
flutter clean
flutter pub get
flutter run -d chrome
```
