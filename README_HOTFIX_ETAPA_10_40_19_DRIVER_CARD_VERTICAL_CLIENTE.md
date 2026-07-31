# RiderX Hotfix 10.40.19 — resumo vertical e cliente no card do Motorista

## Objetivo

Liberar a região central do mapa do Motorista durante a procura e a navegação, mantendo o resumo operacional visível sem ocupar toda a largura da tela.

## Ajustes

- O card superior de métricas do Motorista foi convertido em uma coluna compacta no lado esquerdo.
- A mudança foi aplicada durante:
  - procura de chamadas;
  - deslocamento ao embarque;
  - espera do passageiro;
  - corrida em andamento.
- Distância, chegada, minutos e valor continuam atualizados pelas regras existentes.
- O card inferior da corrida agora mostra:
  - iniciais do passageiro;
  - nome do passageiro;
  - etapa atual;
  - endereço atual de navegação;
  - distância restante;
  - botão de detalhes `...`;
  - ação principal existente (`Cheguei`, `Embarcar`, `Pagamento` ou `Finalizar`).
- O nome é obtido de `DriverController.activeClientData`, retornado junto da corrida ativa.

## Preservado

- Mapbox e navegação nativa.
- Polyline e puck nativo.
- NAV/TOP e 2D/3D.
- Recentrar, voz e rotas alternativas.
- Regras de aceite, chegada, código de embarque, pagamento, finalização, cancelamento e segurança.
- Bottom sheet completo acessado pelo botão `...`.

## Versão

- Motorista: `1.0.32+48`.

## Backend

Não há alterações de banco, Supabase ou Edge Functions.
