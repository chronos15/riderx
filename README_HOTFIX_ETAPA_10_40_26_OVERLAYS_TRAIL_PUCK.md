# RiderX Hotfix 10.40.26 — overlays, rastro da rota e seta nativa

Aplicado sobre o Hotfix 10.40.25.

## Controles e cards do mapa

Durante uma corrida, todos os overlays passam a compartilhar o mesmo ciclo de visibilidade:

- banner superior de instrução;
- card vertical `Faltam / Chegada / Em / Recebe`;
- coluna de controles do lado direito;
- aviso de rota alternativa;
- card inferior com cliente e ação principal.

Ao iniciar ou tocar em qualquer overlay, todos ficam 100% visíveis por 5 segundos. Depois ficam com 5% de opacidade, ou seja, 95% transparentes.

Quando transparentes, os overlays deixam de capturar toque. Um toque na própria área passa para o mapa nativo, restaura todos os elementos e reinicia o temporizador de 5 segundos.

## Polyline progressiva

A rota principal agora possui duas camadas independentes:

1. Um breadcrumb do caminho realmente percorrido, com baixa opacidade.
2. O trecho restante, com opacidade total.

A posição aprimorada local acrescenta pontos ao breadcrumb durante o deslocamento. Conforme o motorista avança, o trecho opaco começa na posição atual e o caminho já realizado permanece como rastro transparente desde a saída, inclusive depois de um reroute.

A atualização visual é limitada por tempo e deslocamento mínimo para não disputar frames com o puck e a câmera.

## Cor única no Live Nav.

O modo clássico e o Live Nav. utilizam exatamente o mesmo renderer e a mesma paleta RiderX:

- tema claro: `#603AF3` → `#A32CE6`;
- tema escuro: `#F27016` → `#FFB020`.

O Live Nav. altera somente o basemap e a câmera 3D. Ele não seleciona uma cor de rota diferente.

## Puck

O modelo GLB foi desativado na navegação. Tanto no modo clássico quanto no Live Nav. é usada a seta oficial 2D do Mapbox, orientada por `PuckBearing.COURSE`.

Isso elimina a inversão do modelo nos eixos 3D e mantém um indicador simples, limpo e legível mesmo com prédios e câmera inclinada.

## Estrutura preservada

- Active Guidance mantida.
- Reroute nativo e watchdog de corredor mantidos.
- Map matching mantido.
- Puck e câmera continuam renderizados localmente.
- Sincronização com Supabase continua em executor separado.
- Nenhuma migration ou Edge Function nova.

## Versão

Motorista: `1.0.39+55`.
