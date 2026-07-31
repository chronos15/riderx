# RiderX Hotfix 10.40.27 — Fluidez da navegação do motorista

## Escopo

Alteração restrita ao motor nativo de navegação incorporado do aplicativo do motorista:

`apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt`

Pagamentos, autenticação, chamadas, Supabase, regras da corrida e layout dos cards não foram alterados.

## Diagnóstico técnico anterior

1. O `enhancedLocation` era apresentado com animações fixadas entre 240–390 ms, embora as amostras normalmente cheguem perto de 1 segundo. O puck terminava a animação cedo e permanecia parado.
2. O bearing usava a leitura recebida quase diretamente; faltava tratamento circular consistente para 359° ↔ 0° e adaptação por velocidade.
3. A rota base e a rota restante criavam novos `PolylineAnnotationManager` a cada renderização, mantendo uma janela em que managers antigos e novos coexistiam.
4. O rastro era convertido com `toList()` a cada atualização da rota restante e podia chegar a 2.400 pontos antes da compactação.
5. O watchdog podia forçar novo reroute apenas 850 ms após o SDK detectar off-route, com cooldown de 2,8 s, favorecendo solicitações concorrentes.
6. Não havia resumo periódico unificado do custo do callback, quantidade de fixes, rastro e reroutes.

## Alterações

### Puck adaptativo

- Estima continuamente o intervalo esperado entre localizações aprimoradas com média móvel.
- Usa quase todo o intervalo previsto na transição visual, entre 360 e 1.350 ms.
- Reduz a duração quando parado ou com precisão muito ruim.
- Não aceita timestamps regressivos.
- Congela bearing em baixa velocidade, jitter, fix antigo ou precisão ruim.

### Bearing

- Normalização circular em 0–360°.
- Menor distância angular para tratar corretamente 359° → 0°.
- Resposta adaptativa: estável em reta/parado e mais rápida em curvas relevantes.
- Fallback para direção entre posições aprimoradas quando o bearing medido não é confiável.

### Polyline persistente

- A camada de alternativas reutiliza o mesmo `PolylineAnnotationManager`.
- A camada de rota restante/rastro reutiliza o mesmo manager.
- A geometria é substituída com `deleteAll()` + criação das annotations, sem destruir/recriar manager, layer e source.
- Isso elimina a troca visual entre layers com IDs diferentes, principal fonte de piscada.

### Rastro limitado

- Espaçamento mínimo adaptativo por velocidade: 4–10 metros.
- Limite reduzido para 900 pontos, com compactação para aproximadamente 450 pontos.
- Removida a cópia integral `toList()` antes da renderização.

### Reroute

- O fallback aguarda 1,8 s após o callback off-route do SDK antes de forçar recálculo.
- Cooldown complementar elevado para 8 s.
- Nenhum reroute complementar começa enquanto uma request já está em andamento.
- Contadores debug registram requests e eventos ignorados pelo cooldown.

### Ponte Flutter

- Uma única mensagem `nativeNavigationTelemetry` é enviada no máximo a cada 750 ms.
- A mensagem agrupa latitude, longitude, bearing, velocidade, precisão, off-route e timestamp.
- A renderização do puck continua 100% nativa e não depende do Flutter/Supabase.

### Métricas debug

A cada 10 segundos, somente em `BuildConfig.DEBUG`, o log `RiderXNavMetrics` apresenta:

- fixes aprimorados e brutos;
- intervalo aprimorado estimado;
- custo médio e máximo do callback;
- quantidade de pontos do rastro;
- reroutes solicitados;
- reroutes ignorados por cooldown.

## Arquivos alterados

- `apps/driver_app/android/app/src/main/kotlin/com/insiders/riderxdriver/RiderXEmbeddedFreeDriveMap.kt`
- `README_HOTFIX_10_40_27_NAVIGATION_FLUIDITY.md`
- `CHANGES_HOTFIX_10_40_27_NAVIGATION_FLUIDITY.patch`

## Validação executada

- ZIP original extraído com sucesso.
- Busca estrutural de todos os pipelines e controladores de navegação.
- Contagem de parênteses, chaves e colchetes do Kotlin: balanceada.
- Confirmada remoção da janela fixa de 240–390 ms.
- Confirmado uso de managers persistentes nas duas camadas de rota.
- Tentativa de `:app:compileDebugKotlin` executada.

A compilação não pôde ser concluída neste ambiente porque o Gradle Wrapper precisava baixar `gradle-8.13-bin.zip`, mas o ambiente não possui acesso de rede (`UnknownHostException: services.gradle.org`). Isto não é apresentado como compilação aprovada.

## Execução local

No diretório raiz do projeto, em Windows PowerShell:

```powershell
cd apps\driver_app
flutter clean
flutter pub get
cd android
.\gradlew.bat :app:compileDebugKotlin
cd ..
flutter analyze
flutter run
```

Para observar as métricas:

```powershell
adb logcat -s RiderXNavMetrics
```

## Testes recomendados

Execute os 20 cenários definidos no roteiro, priorizando inicialmente:

1. parado por 30 segundos;
2. reta a 40 km/h;
3. reta a 80 km/h;
4. curva de 90° e retorno fechado;
5. ruas paralelas;
6. precisão acima de 30 m;
7. desvio real e retorno à rota;
8. corrida simulada de 2 horas;
9. gesto manual e retorno pelo botão recentralizar.

Registre vídeo de tela e `RiderXNavMetrics`. Compare o intervalo estimado com o movimento visual: com fixes perto de 1.000 ms, o puck deve animar por aproximadamente 900–1.100 ms, em vez de terminar perto de 300 ms.

## Riscos restantes

- `TextureView` é necessário para composição do `AndroidView`, mas possui overhead maior que `SurfaceView`.
- O Mapbox pode manter temporariamente o `enhancedLocation` na via anterior em GPS ruim; o watchdog permanece como fallback moderado.
- Túneis, multipath urbano, antena fraca e economia agressiva de bateria continuam limitados pelo hardware.
- As métricas reais de FPS, erro previsto/real e corrida de 2 horas exigem aparelho físico; não foram inventadas neste relatório.
