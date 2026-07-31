# Hotfix 10.39.3 — estabilidade da navegação Mapbox Android

Este hotfix altera somente a Activity nativa de navegação do app Motorista.

## Ajustes

- A rota inicial é solicitada imediatamente com a última posição válida enviada pelo Flutter.
- O puck continua usando exclusivamente a localização aprimorada do Navigation SDK.
- A polyline anterior permanece visível durante transições, atualização de alternativas e reroute.
- A geração da route line foi serializada para impedir resultados assíncronos fora de ordem.
- Conjuntos idênticos de rotas não recriam todas as camadas desnecessariamente.
- A seta usa `PuckBearing.COURSE`, evitando inversão causada pela orientação física do celular.
- A seta foi ampliada progressivamente conforme o zoom.

## Arquivo funcional alterado

`apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt`

Não houve alteração no app Cliente, painel Admin, Supabase, pagamentos ou estados da corrida.
