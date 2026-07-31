# Aplicar pacote simplificado — Hotfix 10.46.5

1. Faça backup do projeto atual.
2. Extraia este ZIP diretamente na raiz do RiderX, mantendo as pastas.
3. Confirme a substituição dos arquivos existentes.
4. Execute:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_hotfix_10_46_5.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh `
  -AsaasEnvironment sandbox
```

Arquivos centrais alterados:

```text
supabase/migrations/044_hotfix_10_46_5_payment_reference_tax_document_scope.sql
supabase/functions/pix_payment_gateway/index.ts
supabase/functions/driver_wallet/index.ts
supabase/functions/_shared/asaas.ts
supabase/functions/asaas_webhook/index.ts
supabase/functions/asaas_gateway_admin/index.ts
supabase/functions/create_payment_checkout/index.ts
supabase/functions/driver_payout/index.ts
supabase/functions/refund_payment/index.ts
```

Depois do deploy, tente novamente **Gerar PIX** no Cliente e **Pagar com Pix** na Carteira do Motorista.
