# RiderX Hotfix 10.40.15 — navegação nativa TOP view no Cliente

## Objetivo

Usar no App Cliente o mesmo pipeline visual nativo do App Motorista durante as
fases `accepted`, `driver_arriving`, `driver_arrived` e `in_progress`, sem usar o
asset `navigation_arrow.png` para representar o motorista.

## Funcionamento

- a posição do motorista continua chegando pelo Supabase Realtime;
- o Flutter envia posição, rumo, velocidade, rota e tema à PlatformView Android;
- o Android injeta a posição remota em um `NavigationLocationProvider`;
- o veículo é desenhado pelo puck oficial do Mapbox Navigation SDK;
- o mapa permanece sempre em TOP view, com norte para cima;
- 2D usa pitch 0°;
- 3D usa pitch 38° e edifícios extrudados;
- a câmera não acompanha automaticamente mudanças de posição ou status;
- o passageiro recentraliza somente pelo botão `my_location`;
- antes do embarque, o destino visual da rota é o ponto de coleta;
- durante a corrida, o destino visual passa a ser o destino final.

## UI preservada

A UI Flutter atual permanece sobre o mapa:

- painel inferior da corrida;
- status Motorista a caminho / chegou / corrida em andamento;
- botão 2D/3D;
- botão de recentralização;
- mapa Light/Dark conforme o tema;
- polyline gradual violeta no tema claro e laranja no escuro;
- origem em bolinha e destino em pin.

## Android

O Cliente agora declara os módulos nativos Mapbox Navigation NDK 27 necessários
para o puck oficial. Configure `MAPBOX_DOWNLOADS_TOKEN` em
`~/.gradle/gradle.properties` ou no ambiente, da mesma forma que no Motorista.

## Executar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_15_client_native_topview.ps1 `
  -Action run
```

Não há alterações no Supabase.
