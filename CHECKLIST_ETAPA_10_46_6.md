# Checklist — Etapa 10.46.6

## Publicação

- [ ] Backup do Supabase concluído.
- [ ] Secrets `ASAAS_API_KEY`, `ASAAS_ENVIRONMENT` e `ASAAS_WEBHOOK_TOKEN` válidos.
- [ ] Migration 045 aplicada.
- [ ] Edge Functions publicadas.
- [ ] `asaas_webhook` publicado sem verificação JWT.
- [ ] Painel Admin publicado.
- [ ] Apps Cliente e Motorista recompilados.
- [ ] Fila do webhook reativada no Asaas.

## Corrida Pix

- [ ] QR Code gerado.
- [ ] Segunda tentativa reutiliza a mesma cobrança.
- [ ] Pagamento confirmado no Asaas.
- [ ] Webhook responde HTTP 200.
- [ ] Transação local fica `approved`.
- [ ] Solicitação é liberada para busca de motorista.
- [ ] Fechar e reabrir o app recupera a cobrança/status.

## Cobrança complementar

- [ ] Diferença calculada corretamente.
- [ ] Cobrança usa o provedor da tarifa original.
- [ ] Segunda tentativa não duplica cobrança.
- [ ] Nova rota permanece pendente antes do pagamento.
- [ ] Nova rota é aplicada depois da confirmação.
- [ ] Motorista recebe atualização somente após a confirmação.

## Carteira do motorista

- [ ] CPF/CNPJ formatado e sincronizado.
- [ ] Pix gerado com QR Code.
- [ ] Timeout seguido de nova tentativa reutiliza a cobrança.
- [ ] Pagamento cria somente um lançamento no razão.
- [ ] Estorno da regularização cria somente um lançamento `topup_refund`.
- [ ] Repetir webhook/reconciliação não duplica a reversão do saldo.
- [ ] Saldo devedor reduz corretamente.
- [ ] Boleto Stripe continua operacional.

## Estornos e repasses

- [ ] Estorno total.
- [ ] Estorno parcial.
- [ ] Dupla solicitação não duplica estorno.
- [ ] Repasse ainda não enviado é reduzido.
- [ ] Repasse já enviado gera reconciliação na carteira.
- [ ] Repasse em processamento registra uma única retenção pendente.
- [ ] Retenção pendente é finalizada atomicamente após o status do Asaas.
- [ ] Status final aparece no Cliente, Motorista e Admin.

## Integridade

- [ ] `webhook_dead_letter = 0`.
- [ ] `approved_not_reflected = 0`.
- [ ] `topup_paid_without_ledger = 0`.
- [ ] `topup_refund_without_ledger = 0`.
- [ ] `transfer_refund_pending_stale = 0`.
- [ ] Nenhuma referência externa ausente.
- [ ] Nenhum erro persistente de conciliação.
- [ ] Relatório JSON da homologação arquivado.
