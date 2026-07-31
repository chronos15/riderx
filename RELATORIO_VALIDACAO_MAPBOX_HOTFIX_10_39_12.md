# Relatório de validação — RiderX Hotfix 10.39.12

## Causa confirmada

Arquivo:

`apps/driver_app/lib/views/home/driver_operation_page.dart`

Componente:

`_NavigationActionButton`

O widget `Material` possuía simultaneamente:

- `borderRadius: BorderRadius.circular(18)`;
- `shape: RoundedRectangleBorder(...)`.

Isso viola a assertion do Flutter em `material.dart`:

`!(shape != null && borderRadius != null)`

Como o mesmo componente constrói vários controles laterais, a exceção era repetida e a árvore visual da navegação ficava vermelha antes de concluir a renderização.

## Ajuste

Foi removido apenas o `borderRadius` direto do `Material`. O `shape` foi preservado como fonte única da geometria do card, incluindo raio e borda temática.

## Verificações realizadas

- busca em todos os arquivos Dart por construtores `Material` com os argumentos diretos `shape` e `borderRadius` simultâneos;
- confirmação de que não restou conflito direto;
- confirmação da presença dos controles NAV/TOP e 2D/3D;
- confirmação da manutenção da rotina que oculta camadas verdes de tráfego;
- comparação do patch aplicado sobre uma cópia limpa do Hotfix 10.39.11;
- validação dos arquivos do ZIP completo e do ZIP de patch.

## Limitação

O ambiente de empacotamento não possui Flutter SDK nem Android SDK, portanto não foi possível executar `flutter analyze`, iniciar um dispositivo ou gerar APK.
