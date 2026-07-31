# Rider X — Hotfix 10.39.9

Este hotfix foi produzido diretamente sobre o projeto completo do Hotfix 10.39.8 e corrige o motivo pelo qual os ajustes visuais e funcionais da navegação ativa existiam no código Android, mas nem sempre apareciam durante a corrida real.

## Causa principal

O fluxo de aceite e início da corrida agendava a abertura da `RiderXNavigationActivity`, porém `loadActiveRide()` não fazia o mesmo ao restaurar uma corrida depois de reabrir o app, voltar de uma interrupção ou recuperar o estado online.

Nesse cenário, a corrida era restaurada corretamente, mas o motorista permanecia na camada `_DriverMapLayer` do Flutter. Como zoom, puck, espessura da polyline, edifícios 3D e câmera manual estavam implementados na Activity Android nativa, parecia que o Hotfix 10.39.8 não havia sido aplicado.

## Correções aplicadas

### Fluxo Flutter → Android

- `loadActiveRide()` agora agenda a navegação automática quando restaura uma corrida nos estados `accepted`, `driver_arriving` ou `in_progress`;
- o agendamento ocorre apenas na restauração inicial, evitando reabrir a Activity a cada polling de 12 segundos;
- a preferência de abertura automática é consultada antes de consumir o evento pendente;
- removido um `return false` duplicado no launcher de navegação.

### Inicialização da navegação ativa

- a route line não é mais enviada ao renderer antes de o estilo Mapbox e suas camadas estarem prontos;
- atualizações recebidas durante o carregamento ficam em fila e somente a versão mais recente é desenhada;
- a câmera inicial usa imediatamente o zoom `19.45` em retrato ou `19.65` em paisagem, com pitch de `60°` em NAV/3D;
- o primeiro GPS casado continua assumindo a câmera depois da inicialização.

### Recentrar manualmente

- ao iniciar um gesto no mapa, `requestNavigationCameraToIdle()` cancela imediatamente o acompanhamento e qualquer transição em curso;
- o estado interno de câmera não pode mais ocultar o botão enquanto o mapa estiver destacado manualmente;
- o acompanhamento volta somente após tocar no botão de recentralização.

### Dica de rota alternativa

- a dica `Toque numa rota cinza` não é mais ocultada por uma atualização de rota recebida logo após o toque;
- ela permanece controlada apenas pelo temporizador de cinco segundos, exceto ao encerrar/limpar a navegação.

### Edifícios 3D

- o controlador agora associa a camada de extrusão à instância real do `Style` carregado;
- se o estilo for recriado, a camada também é recriada, evitando referência a uma camada pertencente ao estilo anterior.

## Arquivos funcionais alterados

- `apps/driver_app/lib/controllers/driver_controller.dart`
- `apps/driver_app/lib/views/home/driver_operation_page.dart`
- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXNavigationActivity.kt`
- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXMap3DBuildingsController.kt`

## Validação

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\verify_hotfix_10_39_9.ps1
```

Saída esperada:

```text
Hotfix 10.39.9 aplicado corretamente.
```

## Build recomendado no Windows

```powershell
cd apps\driver_app
flutter clean
Remove-Item -Recurse -Force .\android\.gradle -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force .\build -ErrorAction SilentlyContinue
flutter pub get
flutter run
```

## Teste funcional obrigatório

1. Aceite uma corrida e confirme que a navegação nativa abre para o embarque.
2. Feche completamente o app sem finalizar a corrida.
3. Abra novamente e fique online; a mesma corrida deve restaurar e abrir a navegação nativa.
4. Inicie a corrida e confirme a nova rota até o destino.
5. Arraste o mapa: ele deve permanecer solto e mostrar o botão de recentralização.
6. Toque em recentralizar: somente então a câmera volta a acompanhar.
7. Toque no mapa com alternativas disponíveis: a dica deve desaparecer somente após cinco segundos.
8. Alterne NAV/TOP e 2D/3D nos temas claro e escuro.
