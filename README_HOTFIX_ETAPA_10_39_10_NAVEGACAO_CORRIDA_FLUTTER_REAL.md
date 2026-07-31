# Hotfix 10.39.10 — navegação da corrida no app do motorista

## Causa real

A tela que permanecia visível durante a corrida era o mapa Flutter:

`DriverOperationPage -> _DriverMapLayer -> AppMapView -> MapboxAppMapView`

Os Hotfixes 10.39.8 e 10.39.9 concentraram os ajustes visuais em `RiderXNavigationActivity.kt`. Isso não corrigia a tela Flutter usada quando a Activity nativa não era aberta, quando a abertura automática estava desabilitada, quando outro provedor estava configurado ou quando o motorista retornava da Activity para o app.

Além disso, o mapa Flutter apagava e recriava todas as polylines a cada rebuild. Como posição e heading do veículo mudam constantemente, a rota era removida repetidamente, causando o piscar.

## Correções feitas no fluxo realmente exibido

### Câmera

- NAV/TOP foi separado de acompanhar/não acompanhar o veículo.
- Mover ou ampliar o mapa desativa somente o acompanhamento.
- O modo NAV/TOP escolhido não é alterado pelo gesto.
- O botão de recentralização só aparece após o motorista mover ou ampliar o mapa.
- O acompanhamento volta apenas ao tocar no botão.
- Zoom NAV padrão:
  - retrato: `19.45`;
  - paisagem: `19.65`.
- Top View usa `17.20`.
- NAV/TOP e 2D/3D permanecem independentes.

### Polyline sem piscar

- Atualizações de posição/heading do veículo não sincronizam mais a rota.
- A geometria possui assinatura própria.
- Uma nova polyline é criada antes de a anterior ser removida.
- Não existe mais um frame vazio entre a rota antiga e a nova.
- Lista vazia transitória durante a corrida mantém a última rota válida.
- A linha da corrida foi ampliada diretamente no mapa Flutter:
  - contorno NAV: `38 px`;
  - linha azul NAV: `26 px`;
  - Top View: `24 px` e `16 px`.
- Alternativas continuam cinzas e mais estreitas.

### Seta do motorista

- Corrida NAV: escala `0.60`.
- Corrida Top View: escala `0.42`.
- Free Drive Flutter NAV: escala `0.13`.
- Free Drive Flutter Top View: escala `0.10`.

Isso aumenta a seta da corrida sem reintroduzir o ícone gigante no Free Drive.

### Dica de rota alternativa

- Não fica mais visível permanentemente.
- Aparece depois de tocar no mapa quando existem alternativas.
- Desaparece automaticamente após cinco segundos.
- Também desaparece após selecionar uma rota cinza.

### Tema e 3D

Durante a corrida, o mapa Flutter usa:

- claro: `mapbox://styles/mapbox/navigation-day-v1`;
- escuro: `mapbox://styles/mapbox/navigation-night-v1`.

O 3D não depende apenas do pitch. A camada `FillExtrusionLayer` descobre a fonte real de edifícios do estilo e usa `height` e `min_height` para extrusão.

## Arquivos funcionais alterados

- `apps/driver_app/lib/views/home/driver_operation_page.dart`
- `apps/driver_app/lib/widgets/app_map_view.dart`
- `apps/driver_app/lib/widgets/mapbox_app_map_view.dart`
- `apps/driver_app/lib/core/config/app_env.dart`
- `apps/driver_app/.env.example`
- `apps/driver_app/pubspec.yaml`
- `scripts/verify_hotfix_10_39_10.ps1`
- `scripts/run_hotfix_10_39_10_navigation.ps1`

A versão do app motorista foi incrementada para `1.0.13+28`.

## Como validar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\verify_hotfix_10_39_10.ps1
```

Para validar e executar o app motorista em um único comando:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_39_10_navigation.ps1 `
  -Action run
```

Ações aceitas: `verify`, `analyze`, `run` e `apk`. Para gerar o APK:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_39_10_navigation.ps1 `
  -Action apk
```

## Teste manual obrigatório

1. Aceite uma corrida e mantenha a tela Flutter da corrida aberta.
2. Confirme o zoom próximo e a seta maior.
3. Movimente o mapa e confirme que ele não volta sozinho.
4. Confirme que o botão de recentralização aparece somente após o gesto.
5. Toque em recentralizar e confirme a retomada do acompanhamento.
6. Alterne NAV/TOP sem alterar 2D/3D.
7. Alterne 2D/3D sem alterar NAV/TOP.
8. Observe a polyline durante o deslocamento e confirme que não desaparece entre atualizações.
9. Toque no mapa e confirme a dica por cinco segundos.
10. Alterne o tema do app e valide os estilos diurno/noturno da navegação.
