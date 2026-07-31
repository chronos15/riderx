# Rider X — Hotfix 10.39.5

## Objetivo

Aprimorar somente a navegação e a camada de mapas do app Motorista, preservando os fluxos de corrida, pagamentos, autenticação e painel administrativo.

## Navegação Mapbox nativa Android

- A Activity nativa aceita rotação pelo sensor. Em paisagem, usa um layout dedicado inspirado em centrais automotivas: manobra ampla no topo esquerdo, limite de velocidade no topo direito, controles laterais e progresso da viagem na base.
- A câmera inicia mais próxima da via: zoom 18.65 em retrato e 18.85 em paisagem, com inclinação de 60 graus no modo navegação 3D.
- O marcador é o puck oficial `mapbox_navigation_puck_icon`, orientado por `PuckBearing.COURSE`, com escala aproximadamente 150% maior que no Hotfix 10.39.4.
- A polyline principal possui largura e contorno maiores para preencher visualmente a rua.
- As renderizações da route line são serializadas. Uma atualização nova aguarda a atual terminar; a linha anterior nunca é limpa antes do novo desenho estar pronto.
- Eventos de GPS e `RouteProgress` atualizam puck, câmera, manobras, seta de conversão, ETA e limite da via, mas não recriam a polyline.
- O reroute nativo fica explicitamente habilitado e a linha anterior permanece durante o cálculo da nova rota.
- Depois que o motorista movimenta o mapa, a câmera fica livre. O acompanhamento só volta ao tocar em **recentralizar**.
- A legenda de seleção de alternativa aparece apenas ao tocar no mapa e desaparece após 5 segundos.
- O limite de velocidade usa `MapboxSpeedInfoApi` e `MapboxSpeedInfoView`; fica oculto quando a via não possui dado disponível.

## Free Drive

Sem corrida ativa, o motorista pode abrir o **Free Drive Mapbox** pelo botão de bússola no mapa ou pelo menu. O modo não desenha rota e permite alternar:

- câmera de navegação ou top view;
- mapa 2D ou 3D;
- tema claro ou escuro.

## Navegadores e preferência automática

Em Configurações > Navegação:

- Mapbox Navigation nativo;
- Waze;
- Google Maps;
- opção para abrir automaticamente ao aceitar uma corrida e ao iniciar o trecho cliente → destino.

O Google Maps é aberto com `driving` para carro e `two-wheeler` para moto, conforme a categoria da corrida.

## Rota selecionada no app Cliente

A migration `032_stage10_39_5_selected_navigation_route.sql` cria `ride_navigation_routes` e uma RPC segura. Quando o motorista usa a navegação Mapbox interna:

1. a rota principal inicial é enviada ao Supabase;
2. ao tocar em uma rota alternativa, a nova rota principal substitui a anterior;
3. o app Cliente recebe a geometria por Realtime;
4. o mapa do Cliente continua em top view e recorta a rota conforme o motorista avança.

Waze e Google Maps não devolvem a geometria escolhida dentro dos aplicativos externos. Nesses modos, o Cliente continua usando a última rota conhecida pelo Rider X; a sincronização exata da alternativa é garantida na navegação Mapbox interna.

## Aplicação

Na raiz do projeto:

```powershell
npx supabase db push
```

Depois:

```powershell
cd apps\driver_app
flutter clean
Remove-Item -Recurse -Force .\android\.gradle -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force .\build -ErrorAction SilentlyContinue
flutter pub get
flutter run
```

Cliente:

```powershell
cd ..\client_app
flutter clean
flutter pub get
flutter run
```

Não é necessário publicar Edge Function neste hotfix.
