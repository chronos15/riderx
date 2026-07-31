# Rider X — Etapa 10.45

## Carteira centralizada e conciliação financeira

A Etapa 10.45 adiciona uma carteira interna por motorista sem substituir os fluxos atuais de corrida, Stripe Connect ou pagamentos físicos.

### Regra financeira

- Saldo positivo: crédito interno do motorista.
- Saldo zero: carteira regular.
- Saldo negativo: taxas da plataforma ainda devidas.
- Corrida física concluída e paga: lança a taxa da plataforma no razão uma única vez.
- Corrida online pré-paga: compensa primeiro o saldo devedor e transfere somente o valor líquido ao motorista.
- Pix/boleto: regularizam a dívida por uma cobrança separada e conciliada pela Stripe.
- Estorno: reverte primeiro o repasse efetivo e recompõe apenas a retenção da carteira usada naquela corrida.

A contabilização começa após a migration 040. Não existe cobrança retroativa em massa.

### Estados

- `normal`: sem restrição.
- `warning`: dívida acima do aviso, mas ainda recebe todas as chamadas permitidas.
- `blocked`: fica offline e não recebe ofertas até regularizar.
- `recovery_only`: recebe somente cartão/Pix online pré-pago; a dívida é retida antes do repasse.

Quando `driver_wallet_auto_recovery` estiver ativo e a conta Stripe estiver pronta, o limite máximo ativa automaticamente `recovery_only`. Sem Stripe pronta, o estado é `blocked`.

### Segurança

- RLS em todas as tabelas.
- Motorista possui somente leitura dos próprios dados.
- Lançamentos, liquidação e ajustes passam por RPCs `security definer`.
- Cada lançamento possui `source_key` único.
- Cada cobrança Stripe possui chave idempotente.
- Ajustes administrativos exigem justificativa e geram `admin_logs`.

### Publicação

1. Backup completo do Supabase.
2. Publicar migration 040.
3. Publicar `driver_wallet`, `driver_wallet_return` e `stripe_payment_webhook`.
4. Confirmar segredos Stripe e webhook de `payment_intent.*`.
5. Executar `supabase/snippets/040_stage10_45_post_deploy_checks.sql`.
6. Publicar Admin 1.0.5.
7. Publicar Driver 1.0.45+60.
8. Manter a carteira desativada inicialmente, validar com motoristas de teste e ativar gradualmente.

### Comandos

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_financial_reconciliation_10_45.ps1 `
  -Mode contracts
```

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_financial_reconciliation_10_45.ps1 `
  -Mode quality
```

### Rollback operacional

Para interromper novas cobranças sem remover dados:

```sql
update public.platform_operation_settings
set driver_wallet_enabled = false
where id = 1;
```

Isso mantém o razão e o histórico, libera o matching normal e impede novos lançamentos físicos. Não apague as tabelas em produção.

### Deploy automatizado

Validar sem publicar:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\deploy_stage_10_45.ps1 `
  -Action validate
```

Aplicar banco e funções na ordem segura:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\deploy_stage_10_45.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh
```

O script interrompe antes de qualquer publicação quando a validação ou a preservação funcional falhar. `driver_wallet` mantém JWT obrigatório; somente o retorno de Checkout e o webhook Stripe são públicos.
