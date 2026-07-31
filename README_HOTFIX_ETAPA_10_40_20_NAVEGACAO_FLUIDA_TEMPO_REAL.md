# RiderX — Hotfix 10.40.20

## Navegação do Motorista fluida e com menor atraso

Este hotfix atua somente no pipeline de localização e renderização da navegação do app Motorista. A estrutura atual foi preservada: Mapbox nativo embutido, Free Drive, NAV/TOP, 2D/3D, polyline, reroute, voz, Supabase Realtime e os cards da Etapa 10.40.19 continuam ativos.

## Causa encontrada

A posição era recebida por dois pipelines ao mesmo tempo:

1. Mapbox Navigation atualizando puck e câmera nativamente.
2. Geolocator atualizando o `DriverController` e reconstruindo grande parte da árvore Flutter.

Além disso, a cada avanço curto na rota o Flutter recortava a polyline, serializava centenas de pontos pelo MethodChannel, recriava annotations nativas e solicitava novamente o modo FOLLOWING da câmera. Essa combinação interrompia animações em andamento e deixava o mapa visualmente atrasado.

## Ajustes aplicados

### Mapbox nativo

- Localização de alta precisão em 300 ms, mínimo de 200 ms.
- Previsão do Navigator em 1.200 ms para compensar captura, map matching e composição da PlatformView.
- Sensores inerciais habilitados para perdas curtas de GNSS.
- Transição do puck em 285 ms e bearing em 220 ms, concluindo antes da próxima amostra.
- Atualizações de rota e ETA não reiniciam mais a câmera FOLLOWING.
- Gradiente da rota reduzido de 18 para 12 segmentos, mantendo o mesmo visual.

### Flutter

- A tela inteira não é mais notificada a cada fix de GPS.
- Cards e textos são atualizados no máximo a cada 750 ms durante corrida.
- A PlatformView nativa não é invalidada por latitude, longitude, bearing e velocidade que já são controlados pelo Mapbox.
- Payload nativo é armazenado em cache.
- A assinatura da rota usa amostras de início, meio e fim, sem percorrer todos os pontos em cada rebuild.
- A polyline só é recortada após avanço visual relevante, evitando bursts de annotations.

### Rastreamento remoto

- O envio da posição do motorista durante a corrida passa a ocorrer a cada 700 ms.
- O Geolocator Flutter permanece ativo para regras, backend e Cliente, mas em 500 ms para não disputar frames com o mapa nativo.

## Estrutura preservada

- Nenhuma tabela ou função Supabase foi alterada.
- Nenhuma regra de status da corrida foi alterada.
- Nenhuma tela foi substituída.
- Nenhuma API de rota foi trocada.
- O mapa, temas, polyline, puck nativo e UI da 10.40.19 foram mantidos.

## Versão

Motorista: `1.0.33+49`

## Execução

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_20_driver_realtime_navigation.ps1 `
  -Action run
```

Validação:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_20_driver_realtime_navigation.ps1 `
  -Action validate
```

APK debug:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_20_driver_realtime_navigation.ps1 `
  -Action apk-debug
```

As opções do `MapboxNavigationApp` são criadas no início do processo Android. Pare totalmente a execução anterior antes do primeiro teste deste hotfix; o script tenta executar `force-stop` automaticamente quando o ADB está disponível.
