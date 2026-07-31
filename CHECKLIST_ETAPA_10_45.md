# Checklist — Etapa 10.45

## Antes do deploy

- [ ] Backup do banco e Storage.
- [ ] Etapas 10.41 a 10.44 aprovadas.
- [ ] Lockfiles atualizados.
- [ ] `flutter analyze` e `flutter test` do Motorista.
- [ ] Typecheck e build do Admin.
- [ ] Contratos Node aprovados.
- [ ] Webhook Stripe recebe `payment_intent.*`.
- [ ] Pix e boleto habilitados na conta Stripe usada.

## Ordem

- [ ] Migration 040.
- [ ] Edge Function `driver_wallet_return`.
- [ ] Edge Function `driver_wallet`.
- [ ] Edge Function `stripe_payment_webhook`.
- [ ] Admin 1.0.5.
- [ ] Driver 1.0.45+60.

## Teste funcional

- [ ] Corrida em dinheiro gera uma única taxa negativa.
- [ ] Repetir confirmação não duplica lançamento.
- [ ] Aviso é exibido no primeiro limite.
- [ ] No limite máximo, motorista fica bloqueado ou em recuperação digital.
- [ ] Corrida digital reduz a dívida antes do repasse.
- [ ] Repasse líquido corresponde ao bruto menos retenção.
- [ ] Pix atualiza a carteira após webhook.
- [ ] Boleto atualiza após compensação.
- [ ] Estorno recompõe somente a parcela retida.
- [ ] Admin consegue ajustar com justificativa.
- [ ] Carteira desativada preserva os fluxos anteriores.

## Ativação gradual

- [ ] Executar `deploy_stage_10_45.ps1 -Action validate`.
- [ ] Executar `deploy_stage_10_45.ps1 -Action all`.
- [ ] Confirmar `driver_wallet_enabled=false` após o deploy.
- [ ] Selecionar motoristas internos para o teste.
- [ ] Ativar a carteira somente após validar Pix, boleto, retenção e estorno.
- [ ] Monitorar lançamentos duplicados, repasses pendentes e bloqueios por 24 horas.
