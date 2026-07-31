# RiderX Hotfix 10.40.25 — controles, Live Nav. e reroute robusto

Aplicado sobre o Hotfix 10.40.24.

## Controles do mapa do Motorista

- A coluna direita começa exatamente na mesma altura do card vertical de métricas à esquerda.
- A posição não muda quando o botão de recentralização aparece ou desaparece; o espaço é preservado.
- Ao iniciar uma corrida, os controles ficam 100% visíveis por 5 segundos.
- Depois de 5 segundos sem interação, ficam 95% transparentes.
- Toque no mapa, arraste da câmera ou toque em qualquer controle restaura 100% da opacidade por mais 5 segundos.

## Live Nav.

- A polyline usa a mesma paleta RiderX em modo clássico e Live Nav.
- Tema claro: gradiente violeta `#603AF3` → `#A32CE6`.
- Tema escuro: gradiente laranja `#F27016` → `#FFB020`.
- O puck 3D local foi orientado com rotação Z em 0°, pois a frente do modelo aponta para +Y. O rumo continua vindo do `PuckBearing.COURSE`.

## Reroute

O reroute agora possui duas camadas:

1. Reroute automático do Mapbox Navigation SDK com Active Guidance.
2. Watchdog local de corredor, executado fora da sincronização com o servidor.

O watchdog usa a localização GPS bruta apenas para detectar afastamento real da rota. O puck e a câmera continuam usando `enhancedLocation`, preservando map matching e suavidade.

Quando o veículo permanece fora do corredor por cerca de 2,2 segundos, ou se afasta muito da rota:

- uma rota nova é solicitada a partir do GPS bruto recente;
- a restrição de bearing é removida durante reroute, permitindo retorno, conversão ou via em sentido diferente;
- requests travadas expiram em 6 segundos;
- callbacks antigos são ignorados por revisão;
- a nova polyline é aplicada localmente assim que o Router responde;
- a sincronização da geometria com o Cliente continua em executor separado.

Nenhuma migration Supabase ou Edge Function é necessária.

## Versão

Motorista: `1.0.38+54`.
