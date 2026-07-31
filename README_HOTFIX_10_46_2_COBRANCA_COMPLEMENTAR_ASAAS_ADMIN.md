# Hotfix 10.46.2 — Cobrança complementar e acesso ao Asaas

## Correções

- O backend `create_payment_checkout` agora extrai mensagens de erros estruturados do Supabase/Stripe e não retorna mais `[object Object]`.
- A versão do backend foi atualizada para `10.46.2` para facilitar a confirmação do deploy.
- O app Cliente converte respostas opacas como `[object Object] [backend ...]` em mensagem legível, preservando a versão do backend.
- O painel Admin ganhou o item lateral **Pagamentos e Asaas**.
- A página possui validação visual da credencial, token de webhook, ambiente e versão da Edge Function.
- Configurações de Pix, Asaas, repasses e carteira foram retiradas da área de despacho e agrupadas na nova tela.

## Publicação

1. Publique as Edge Functions `create_payment_checkout` e `asaas_gateway_admin`.
2. Recompile e publique o painel Admin.
3. Recompile o app Cliente.
4. No Admin, abra **Pagamentos e Asaas**, clique em **Validar conexão**, habilite o Asaas e publique.

## Comando rápido da função

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_hotfix_10_46_2.ps1 `
  -ProjectRef cfrhwerykoipspvuxsvh
```

Nenhuma migration nova é necessária para este hotfix. A migration `041_stage10_46_asaas_pix_multigateway.sql` da Etapa 10.46 continua sendo o requisito de banco.
