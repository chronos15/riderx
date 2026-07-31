# RiderX Hotfix 10.40.18 — Busca clean no Cliente e Motorista

## Objetivo

Aplicar o mesmo padrão visual clean e translúcido da tela de acompanhamento aos estados de busca e operação, sem alterar mapa, Realtime, regras de matching, cobrança ou transições da corrida.

## Cliente — buscando motorista

Durante `searching`, o painel grande deixa de ocupar o mapa e passa a usar dois cards glass:

- Card superior:
  - valor estimado;
  - distância total;
  - tempo restante estimado de busca;
  - progresso da janela de busca.
- Card inferior:
  - `Buscando motorista...` no início;
  - `Chamando motoristas próximos` quando há ofertas enviadas;
  - `Aumentando espaço de busca` quando a busca entra no último minuto ou o raio foi ampliado;
  - botão `...` para abrir todos os detalhes e ações existentes.

Quando um motorista aceita, o card compacto mantém nome, carro e placa e passa a indicar:

- `Motorista próximo · vá ao embarque`;
- `No local de embarque`;
- `Viagem em andamento`.

## Motorista — padrão clean

O mesmo padrão foi aplicado em três momentos:

### Online procurando chamadas

- Card superior com status online, quantidade de chamadas, GPS e última atualização.
- Card inferior com `Buscando chamadas...`, mensagem do matching e botão `...`.
- O painel completo continua disponível pelo botão `...`.

### Nova chamada

- Card superior com valor, distância até o embarque, distância da viagem e duração.
- Card inferior compacto com origem, destino, contador de aceite, dispensar e botão `...`.
- Os detalhes completos de rota e pagamento permanecem no bottom sheet.

### Corrida ativa

- Card superior com distância restante, horário de chegada, minutos e ganho previsto.
- Card inferior compacto com estado operacional, local-alvo e ação principal:
  - `Cheguei`;
  - `Embarcar`;
  - `Finalizar`.
- O botão `...` abre o painel completo, preservando navegação externa, pagamento, segurança e cancelamento.

## Regras preservadas

- Mapbox atual dos dois apps.
- Tema Light/Dark.
- Polyline, puck nativo, TOP/NAV e 2D/3D.
- Supabase Realtime.
- Expansão automática do raio de busca.
- Retry e expiração atuais.
- Aceite atômico da corrida.
- Pagamentos e código de embarque.
- Recentrar manual no Cliente.
- Safe Area Android.

## Versões

- Cliente: `1.0.29+44`.
- Motorista: `1.0.31+47`.

## Execução

Validar os dois apps:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_18_clean_search_ui.ps1 `
  -App both `
  -Action validate
```

Executar o Cliente:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_18_clean_search_ui.ps1 `
  -App client `
  -Action run
```

Executar o Motorista:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_18_clean_search_ui.ps1 `
  -App driver `
  -Action run
```

Não exige `supabase db push` ou deploy de Edge Functions.
