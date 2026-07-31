# RiderX Hotfix 10.40.23 — Live Nav. opcional

Este hotfix adiciona ao mapa do aplicativo **RiderX Motorista** a preferência persistente **Live Nav.**. O recurso altera somente a apresentação nativa da navegação; a corrida, o matching, o reroute, a voz, as rotas alternativas e a sincronização existentes continuam na mesma estrutura.

## Como usar

Na tela do mapa do Motorista, toque no botão vertical **LIVE**.

- **Ligado:** usa Mapbox Standard, objetos 3D, câmera com pitch elevado e puck nativo 3D quando o botão 3D estiver ativo.
- **Ligado + 2D:** mantém Mapbox Standard, mas usa o puck oficial 2D e câmera sem inclinação.
- **Desligado:** retorna imediatamente aos estilos RiderX Light/Dark e ao puck oficial 2D já usados no projeto.

A preferência é gravada no aparelho e restaurada ao abrir novamente o app. Ao ativar Live Nav., o modo 3D é habilitado como padrão, mas o motorista pode alternar para 2D normalmente.

## Estrutura preservada

O fluxo visual continua local e independente da rede:

```text
GPS / sensores
    ↓
Mapbox Navigation SDK
    ↓
map matching + posição aprimorada
    ↓
puck e câmera nativos (alta frequência, no aparelho)
    ↓
fila separada de sincronização (Supabase, frequência menor)
```

O Live Nav. reaproveita a Active Guidance e o reroute nativo da etapa 10.40.22. A posição enviada ao servidor não controla o desenho do mapa, portanto uma conexão lenta não deve bloquear o puck ou a câmera.

## Recursos visuais

- Mapbox Standard com preset `day` ou `night` conforme o tema do app.
- Objetos 3D controlados pelo botão 2D/3D.
- Câmera de navegação com pitch de até 67° no modo NAV.
- Puck 3D local em `android/app/src/main/assets/riderx_navigation_car.glb`.
- Puck oficial Mapbox Navigation em 2D.
- Polyline, marcadores, camada abaixo do puck e gradiente existentes preservados.

## Executar

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_23_live_nav.ps1 `
  -Action run
```

Validar:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_23_live_nav.ps1 `
  -Action validate
```

Gerar APK debug:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_23_live_nav.ps1 `
  -Action apk-debug
```

Não há migration, alteração de RPC ou Edge Function nesta entrega.
