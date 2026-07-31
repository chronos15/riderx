# Relatório de validação — Hotfix 10.39.11

## Causa identificada

Dois grupos de componentes da navegação Flutter possuíam cores escuras literais, por exemplo `0xEC161A20` e `0xFF171A1F`. Como essas cores não consultavam `Theme.of(context).brightness`, o tema claro continuava exibindo cards escuros.

A linha verde não era criada pelo gerenciador de polyline do RiderX. Ela vinha das camadas de tráfego/congestionamento do estilo de navegação ou da camada de tráfego da route line nativa.

## Correção implementada

- superfícies e textos dos cards agora são calculados por tema;
- as camadas lineares de tráfego do estilo Flutter são ocultadas após `onStyleLoaded`;
- camadas com prefixo `riderx-` são preservadas;
- o Navigation SDK nativo usa `hideTraffic(style)` na inicialização e após o desenho;
- a versão do motorista foi incrementada para `1.0.14+29`.

## Validação estrutural

- `git diff --check`: aprovado;
- marcadores de tema claro: presentes;
- ocultação Flutter por `visibility = none`: presente;
- ocultação nativa por `hideTraffic(style)`: presente em dois pontos;
- polyline RiderX azul: preservada;
- alternativas cinzas: preservadas.

## Limitação do ambiente

O ambiente de empacotamento não possui Flutter SDK nem Android SDK configurados. Por isso, a compilação final e o teste em dispositivo devem ser executados pelo script incluído no projeto.
