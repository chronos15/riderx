# RiderX — Etapa 10.44: estabilidade conservadora da navegação

Esta etapa preserva a arquitetura Mapbox já funcional e aplica apenas duas proteções direcionadas:

1. **Motorista:** backup pós-reroute. A câmera só recebe uma nova solicitação de `FOLLOWING` quando, após 700 ms ou 1.600 ms, continua fora de `FOLLOWING` sem qualquer gesto manual. O fluxo normal, Free Drive, NAV/TOP, 2D/3D, Live Nav, rota e puck permanecem no pipeline atual.
2. **Cliente:** posições duplicadas ou atrasadas deixam de reiniciar a animação do motorista. Uma correção grande do relógio de origem é aceita somente depois de uma interrupção longa, evitando bloquear o tracking até reiniciar o app.

## Proteções contra regressão

- O guard pós-reroute é cancelado ao tocar/arrastar o mapa, abrir overview, recentralizar ou destruir a tela.
- Nenhuma recuperação é feita quando a câmera já está em `FOLLOWING` ou `TRANSITION_TO_FOLLOWING`.
- A alteração do Cliente possui dupla barreira: Dart e Kotlin nativo.
- Testes Kotlin cobrem câmera presa, gesto manual, timestamps duplicados, atrasados e rebase de relógio.
- Supabase, painel Admin, pagamentos, matching, agendamentos e Edge Functions não foram alterados.

## Execução recomendada

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_navigation_stability_10_44.ps1
```

Para validação estrutural sem Flutter/Gradle:

```powershell
python .\scripts\verify_stage_10_44.py --enforce-preserved
```

## Teste manual obrigatório

1. Iniciar uma corrida no Motorista e confirmar que NAV/TOP, 2D/3D e recenter permanecem iguais.
2. Sair da rota e aguardar reroute. A câmera deve continuar/retornar ao veículo sem abrir overview permanente.
3. Arrastar o mapa durante ou logo após reroute. O sistema não pode recentralizar sozinho.
4. No Cliente, acompanhar o motorista com duas streams Realtime ativas; o puck não deve reiniciar animação com o mesmo timestamp.
5. Fechar e abrir os dois apps durante uma corrida e confirmar restauração.

## Rollback

O pacote simplificado inclui somente os arquivos alterados. Para rollback, restaure esses arquivos a partir da Etapa 10.43. Não há migration ou alteração de dados para desfazer.
