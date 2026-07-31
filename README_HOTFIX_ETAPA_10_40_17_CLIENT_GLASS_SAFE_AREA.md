# RiderX Hotfix 10.40.17 — Cards translúcidos e Safe Area no Cliente

## Objetivo

Melhorar a tela de acompanhamento do Cliente sem alterar o mapa nativo, o fluxo da corrida ou as regras existentes.

## Alterações visuais

- Card superior e card compacto do motorista receberam superfície translúcida.
- Tema claro: branco com 78% de opacidade.
- Tema escuro: fundo `#10131A` com 66% de opacidade.
- Blur leve de 13 px, borda translúcida e sombra reduzida.
- O mapa permanece visível atrás dos cards.

## Correção da área segura Android

- Toda a tela do mapa agora fica dentro de `SafeArea(top: true)`.
- Os controles superiores não recebem padding duplicado.
- A status bar e a navigation bar permanecem habilitadas.
- As cores e o brilho dos ícones acompanham o tema.
- Os temas Android definem barras sólidas e evitam conteúdo no recorte da tela.

## Regras preservadas

- Mapbox nativo atual.
- Supabase Realtime.
- Localização do motorista.
- TOP view.
- Alternância 2D/3D.
- Recentrar somente pelo botão.
- Puck nativo.
- Polyline e marcadores atuais.
- Bottom sheet detalhado aberto pelo botão `...`.

## Versão

Cliente `1.0.28+43`.

## Execução

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_17_client_glass_safe_area.ps1 `
  -Action run
```

Não exige `supabase db push` ou deploy de Edge Functions.
