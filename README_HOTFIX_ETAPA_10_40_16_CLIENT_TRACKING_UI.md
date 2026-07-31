# RiderX Hotfix 10.40.16 — UI clean de acompanhamento no Cliente

## Objetivo

Aplicar no app Cliente o layout clean aprovado para o acompanhamento da corrida, sem trocar o mapa nativo atual e sem alterar as regras operacionais já existentes.

## O que mudou

Durante os estados `accepted`, `driver_arriving`, `driver_arrived` e `in_progress`:

- o bottom sheet grande deixa de permanecer aberto sobre o mapa;
- um card superior flutuante mostra distância restante, horário previsto, minutos restantes e valor total;
- um card inferior compacto mostra foto, avaliação, nome do motorista, veículo, placa e quilômetros restantes;
- o botão `...` abre o bottom sheet completo com todas as informações e ações anteriores;
- o mapa continua livre e com maior área útil.

## O que foi preservado

- Mapbox nativo atual;
- localização do motorista via Supabase Realtime;
- TOP view do Cliente;
- alternância 2D/3D;
- botão de recentralização manual;
- sem recentralização automática;
- puck/seta nativa Mapbox;
- polyline e temas Light/Dark;
- código de embarque;
- cancelamento, segurança, pagamento, avaliação e detalhes;
- regras de status e fluxo da corrida.

## Arquivos principais

- `apps/client_app/lib/views/home/client_home_page.dart`
- `apps/client_app/pubspec.yaml`
- `scripts/run_hotfix_10_40_16_client_tracking_ui.ps1`

## Versão

Cliente: `1.0.27+42`
