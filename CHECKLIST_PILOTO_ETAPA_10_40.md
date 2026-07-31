# Checklist de piloto — RiderX 10.40

## Build e ambientes

- [ ] Criar projetos Supabase separados para homologação e produção.
- [ ] Restringir os tokens Mapbox por package, SHA e domínio.
- [ ] Gerar e versionar os lockfiles.
- [ ] Configurar keystore Cliente.
- [ ] Configurar keystore Motorista.
- [ ] Gerar AAB release dos dois apps.
- [ ] Confirmar `applicationId` e Firebase de cada app.

## Banco e Edge Functions

- [ ] Executar migration 033 em homologação.
- [ ] Publicar `request_ride`.
- [ ] Confirmar secret `MAPBOX_ACCESS_TOKEN` no Supabase.
- [ ] Validar que nova solicitação online grava `payment_provider = stripe`.
- [ ] Validar que corrida física grava `payment_provider = driver_physical`.
- [ ] Confirmar ausência de solicitação ativa com Mercado Pago.

## Corrida

- [ ] Solicitar corrida com cartão/Stripe.
- [ ] Solicitar corrida com Pix online.
- [ ] Solicitar corrida com dinheiro.
- [ ] Solicitar corrida com Pix físico.
- [ ] Solicitar corrida com cartão físico.
- [ ] Aceitar simultaneamente em dois motoristas e confirmar apenas um vencedor.
- [ ] Minimizar e restaurar os dois apps durante a corrida.
- [ ] Desligar internet por 30 segundos e restaurar.
- [ ] Finalizar perto do destino.
- [ ] Finalizar longe do destino com motivo obrigatório.
- [ ] Simular salto de GPS e confirmar que não aumenta a cobrança.

## Navegação

- [ ] Free Drive em retrato.
- [ ] Navegação até o cliente em retrato.
- [ ] Navegação até o destino em retrato.
- [ ] Alternar NAV/TOP.
- [ ] Alternar 2D/3D.
- [ ] Recalcular rota fora do trajeto.
- [ ] Selecionar rota alternativa.
- [ ] Confirmar que a polyline não pisca nem fica abaixo da rua.

## Financeiro

- [ ] Conferir valor estimado Mapbox servidor versus tela.
- [ ] Conferir valor final e taxa da plataforma.
- [ ] Conferir transferência Stripe Connect.
- [ ] Reprocessar webhook duplicado sem duplicar pagamento.
- [ ] Testar reembolso.
- [ ] Testar motorista sem onboarding Connect concluído.

## Observabilidade

- [ ] Ativar Crashlytics ou Sentry.
- [ ] Criar alerta para Edge Function com erro.
- [ ] Criar alerta para repasse Stripe falho.
- [ ] Definir canal de suporte do piloto.
- [ ] Definir grupo limitado de clientes e motoristas.
