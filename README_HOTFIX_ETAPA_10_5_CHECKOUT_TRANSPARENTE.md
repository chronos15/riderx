# Rider X — Hotfix 10.5: Checkout Transparente

Este hotfix substitui o Checkout Pro hospedado pelo Checkout Transparente do
Mercado Pago no app Cliente.

## Comportamento

- O pagador não precisa ter conta Mercado Pago.
- PIX é gerado dentro do app com QR Code e código copia-e-cola.
- O PIX pode ser pago por qualquer banco ou carteira compatível.
- Cartão é preenchido dentro do app e tokenizado pelo Mercado Pago.
- Rider X nunca recebe nem persiste número completo do cartão ou CVV.
- O Cliente pode cadastrar cartões na Carteira.
- Cartões salvos exibem somente bandeira, validade e quatro últimos dígitos.
- Por regra de segurança do provedor, o CVV é solicitado novamente ao usar um
  cartão salvo.
- Um pagamento só fica como pago após resposta `approved` do provedor.
- A Edge Function consulta o pagamento periodicamente como fallback do webhook.
- A busca por motorista só começa após a aprovação do pré-pagamento online.
- Estornos integrais e parciais continuam usando a mesma transação aprovada.
- Desafios 3DS do banco emissor são abertos somente quando forem exigidos.

## Segurança

- Access Token e assinatura do webhook permanecem apenas no Supabase.
- A Public Key é entregue ao formulário incorporado para tokenização.
- Idempotência é aplicada em toda criação de pagamento.
- O valor é lido do banco e comparado com o valor devolvido pelo provedor.
- O backend confere se um cartão salvo pertence ao cliente autenticado.
- Cartões de demonstração antigos, sem token ou referência real, são removidos.
- Tabelas internas de clientes do provedor não são acessíveis pelo app.
- A confirmação visual do app nunca substitui o status financeiro do gateway.

## Configuração do Mercado Pago

Use credenciais da mesma aplicação e do mesmo ambiente:

```powershell
npx supabase secrets set MERCADO_PAGO_ACCESS_TOKEN="SEU_ACCESS_TOKEN"
npx supabase secrets set MERCADO_PAGO_PUBLIC_KEY="SUA_PUBLIC_KEY"
npx supabase secrets set MERCADO_PAGO_WEBHOOK_SECRET="SUA_ASSINATURA"
npx supabase secrets set MERCADO_PAGO_ENVIRONMENT="production"
```

Para PIX, a conta vendedora do Mercado Pago precisa possuir uma chave PIX
cadastrada. Isso é requisito da conta recebedora; o passageiro não precisa criar
conta no Mercado Pago.

Mantenha o webhook no evento **Pagamentos**:

```text
https://SEU_PROJECT_REF.supabase.co/functions/v1/payment_webhook
```

## Publicação

Na raiz do projeto:

```powershell
npx supabase db push
npx supabase functions deploy create_payment_checkout
```

O `db push` deve aplicar:

```text
025_stage10_5_transparent_checkout.sql
```

Não é necessário republicar `payment_webhook` quando ele já estiver na versão
da Etapa 10.4.

Atualize o Cliente:

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter run
```

O novo componente WebView requer Android 7.0/API 24 ou superior e iOS 13 ou
superior.

## Testes mínimos

1. Escolha PIX online pré-pago e solicite uma corrida.
2. Gere o QR Code e pague por outro banco.
3. Confirme que o status muda para pago sem tocar em um botão de confirmação.
4. Confirme que a busca por motorista começa somente após `approved`.
5. Faça pagamento por cartão aprovado e cartão recusado.
6. Feche e reabra o app durante um PIX pendente e confirme a restauração.
7. Cadastre um cartão na Carteira, feche o app e use-o em outra solicitação.
8. Confirme que o cartão salvo pede somente CVV e CPF.
9. Cancele antes do aceite e valide o estorno integral.
10. Cancele após o aceite e valide taxa retida e estorno parcial.

Versão do Cliente: `1.0.5+20`.
