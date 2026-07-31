# RiderX Hotfix 10.46.11 — Teclado do passageiro e cancelamento

## Escopo

O hotfix altera exclusivamente o `client_app` e otimiza a abertura do teclado nos fluxos:

- **Para quem é a viagem? → Adicionar passageiro**
- **Cancelar corrida → detalhar o motivo**

Não há alteração de banco de dados, Supabase, Edge Functions, pagamentos, cálculo de rota, preço ou tracking.

## Correções

### Adicionar passageiro

- O formulário deixou de abrir como segundo bottom sheet empilhado.
- O formulário agora usa rota fullscreen opaca e preserva o estilo visual existente.
- O Mapbox permanece pausado pelo fluxo fullscreen do planejador.
- O foco do nome é solicitado somente após a transição da rota.
- Controllers e FocusNodes pertencem ao ciclo de vida da página.
- O formulário não usa `MediaQuery.viewInsets` nem `AnimatedPadding` para reconstruir todo o conteúdo.
- O botão rápido de adicionar abre diretamente o formulário, sem abrir primeiro a lista de passageiros.

### Cancelar corrida

- O cancelamento deixou de abrir como bottom sheet sobre o Mapbox.
- A home pausa frota, tickers, sincronizações visuais e remove o mapa da composição antes da rota abrir.
- A tela usa rota fullscreen opaca e `Scaffold.resizeToAvoidBottomInset`.
- O campo de detalhe usa controller e focus node persistentes.
- O foco é solicitado após o campo entrar na árvore, sem competir com o `setState`.
- O shimmer contínuo foi substituído por indicador leve.
- O formulário inteiro não depende mais de `MediaQuery.viewInsets`.

## Arquivos alterados

- `apps/client_app/lib/widgets/trip_planner_sheet.dart`
- `apps/client_app/lib/widgets/ride_cancellation_sheet.dart`
- `apps/client_app/lib/views/home/client_home_page.dart`

## Validação local recomendada

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter analyze
flutter build apk --debug
```

Teste em aparelho físico:

1. Abra “Planeje sua viagem”.
2. Abra “Para quem é a viagem?”.
3. Toque em adicionar passageiro e alterne entre nome e telefone.
4. Feche sem salvar e abra novamente.
5. Inicie uma solicitação e abra “Cancelar”.
6. Selecione “Outro” ou um motivo que exige detalhe.
7. Digite, apague, feche o teclado e volte.
8. Confirme que o mapa retorna sem tela branca e com uma sincronização consolidada.
