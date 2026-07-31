# RiderX Hotfix 10.40.34 — Fluidez do mapa do cliente

## Diagnóstico

O mapa nativo do `client_app` recebia posições corretas do Supabase Realtime, porém cada amostra era animada por apenas `260 ms`, independentemente do intervalo real entre as mensagens. Quando a próxima amostra chegava após aproximadamente 1 segundo, o puck se movia por 260 ms e ficava parado pelo restante do intervalo.

A mesma chamada `update` do MethodChannel também reenviava posição, rota completa, tema, padding e demais configurações. No Flutter, `_handleDriverLocation` executava `notifyListeners()` para cada amostra, fazendo a Home participar do ciclo de atualização visual do mapa.

Outros problemas encontrados:

- `horizontalAccuracy` era sempre definida como `5.0`, descartando a precisão real;
- o puck era interpolado diretamente entre duas coordenadas, podendo cortar esquinas;
- não havia política específica para gaps longos, ruído parado ou pequenos recuos;
- a geometria enviada ao Android era a rota restante recalculada visualmente em cada posição, alterando a configuração junto com o tracking.

## Solução aplicada

O tracking foi separado em dois canais lógicos:

- `updateConfiguration`: rota, tema, 2D/3D, padding, destino e waypoint;
- `updateDriverLocation`: somente latitude, longitude, bearing, velocidade, precisão e timestamp.

Cada atualização Realtime gera exatamente um alvo no Flutter. O Kotlin mede o intervalo real, calcula a duração, projeta o movimento sobre a polyline e entrega ao `NavigationLocationProvider` o alvo mais os keypoints intermediários. Não existe envio frame a frame pelo MethodChannel.

### Duração adaptativa

Referências resultantes:

- 800 ms entre amostras: 688 ms de animação;
- 1.000 ms: 860 ms;
- 1.500 ms: 1.100 ms, já limitado;
- gaps acima de 3 segundos: correção controlada entre 620 e 1.350 ms conforme a distância.

Após a animação chegar ao alvo, o puck fica parado. Não há extrapolação nem previsão de movimento sem nova posição confirmada.

### Movimento sobre a rota

O planejador `RiderXClientDriverMotionSmoother`:

1. projeta o ponto visual atual e o novo alvo na polyline;
2. extrai o subtrecho entre os dois progressos;
3. preserva vértices de curvas e densifica o caminho em intervalos de até 7,5 m;
4. limita a 48 keypoints por atualização;
5. envia a sequência ao provider nativo do Mapbox.

Quando a posição não está próxima da rota, o sistema usa correção direta controlada. Uma rota nova invalida o progresso anterior e passa a ser usada na atualização seguinte.

### Bearing

O bearing combina a geometria do movimento e o valor reportado pelo motorista. Pequenas oscilações são suavizadas. Curvas com mudança relevante usam transição mais curta, limitada a 380 ms, para a seta responder sem girar bruscamente ou ficar atrasada.

### Ruído, recuo e gaps

- motorista parado: deslocamentos dentro do raio de ruído da precisão são ignorados;
- pequeno recuo sobre a rota: ignorado quando representa ruído;
- correção maior para trás: limitada gradualmente;
- salto impossível em intervalo curto: rejeitado;
- gap acima de 3 segundos: nenhuma posição é inventada; a próxima amostra faz uma correção curta e limitada.

### Rebuilds Flutter

`RideController` passou a expor um `ValueNotifier<DriverLocationModel?>` exclusivo para o mapa. A Home não recebe `notifyListeners()` a cada ponto. O rebuild geral ocorre apenas quando:

- chega a primeira localização;
- a rota precisa ser forçada/alterada;
- o ETA em minutos muda;
- a distância exibida muda de faixa de 0,1 km.

A geometria nativa usada para tracking é estável e só muda em uma rota nova ou reroute.

## Arquivos alterados

- `apps/client_app/android/app/src/main/kotlin/com/insiders/riderx/RiderXClientDriverMotionSmoother.kt` — novo planejador de movimento remoto.
- `apps/client_app/android/app/src/main/kotlin/com/insiders/riderx/RiderXClientRideMap.kt` — canal leve, keypoints, precisão real e durações adaptativas.
- `apps/client_app/lib/widgets/native_driver_tracking_map.dart` — separação de configuração/localização e listener direto.
- `apps/client_app/lib/controllers/ride_controller.dart` — alvo dedicado e redução de rebuilds.
- `apps/client_app/lib/views/home/client_home_page.dart` — rota nativa estável e conexão do notifier.
- `artifacts/validation/hotfix_10_40_34/RiderXClientDriverMotionSmootherVerification.kt` — cenários executáveis do planejador.
- `scripts/verify_hotfix_10_40_34.py` — verificação estrutural do hotfix.

## Escopo preservado

Não foram alterados:

- `driver_app`;
- banco, migrations, RPCs ou Edge Functions;
- pagamentos;
- estados e fluxo da corrida;
- layout visual do cliente;
- Supabase Realtime;
- câmera TOP;
- puck e mapa nativos Mapbox.

## Resultado das validações neste ambiente

- planejador Kotlin compilado com `kotlinc -Werror`: aprovado;
- cenários Kotlin: aprovados;
- verificação estrutural: 49/49;
- verificações anteriores preservadas: 10.40.31 (52), 10.40.32 (39) e 10.40.33 (45);
- parser Kotlin do arquivo Android: nenhum diagnóstico sintático;
- `flutter analyze`: não executado porque o executável Flutter não está instalado neste ambiente;
- `:app:compileDebugKotlin`: iniciado, mas o Gradle Wrapper não conseguiu baixar o Gradle 8.13 porque este ambiente não possui resolução/acesso externo.

Os resultados e logs relevantes estão em `artifacts/validation/hotfix_10_40_34/`.

## Como testar

1. Extraia o hotfix sobre o 10.40.33.
2. No `apps/client_app`, execute `flutter clean`, `flutter pub get`, `flutter analyze` e `flutter run`.
3. Use um motorista real ou simulador que publique precisão, bearing, velocidade e timestamp.
4. Observe o puck durante pelo menos dois minutos em cada intervalo: 800 ms, 1 s e 1,5 s.
5. Percorra uma reta, uma esquina de 90 graus e uma rotatória.
6. Pare completamente; o puck não deve oscilar com amostras de poucos metros.
7. Arranque e freie; a seta deve reagir sem teletransporte.
8. Interrompa as posições por 3 a 5 segundos; o puck deve parar e corrigir somente quando chegar nova amostra.
9. Force reroute; a próxima atualização deve seguir a nova geometria.
10. Coloque o cliente em background por alguns segundos e retorne; deve ocorrer correção controlada, sem previsão durante o período sem amostras.
11. Arraste o mapa e valide que a câmera TOP permanece estável e não é recentralizada por atualização de posição.
