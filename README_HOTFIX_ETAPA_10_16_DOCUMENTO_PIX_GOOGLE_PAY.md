# Rider X — Hotfix 10.16: documento no perfil, PIX e Google Pay

Este hotfix consolida os ajustes de identidade do pagador e das telas de
pagamento do app Cliente.

## Entregas

### CPF ou CNPJ no perfil

- o cadastro do Cliente passa a exigir CPF ou CNPJ;
- o campo aceita CPF e CNPJ na mesma entrada;
- máscara dinâmica: `000.000.000-00` ou `00.000.000/0000-00`;
- validação dos dígitos verificadores no Flutter e no PostgreSQL;
- armazenamento normalizado, somente com números;
- índice único para impedir o mesmo documento em duas contas;
- o tipo (`CPF`/`CNPJ`) é derivado automaticamente;
- depois do primeiro cadastro o documento fica bloqueado contra edição;
- contas antigas sem documento podem cadastrá-lo uma única vez em
  `Conta → Dados pessoais`.

O backend do PIX e dos cartões ignora qualquer documento enviado pelo app e
sempre lê `profiles.tax_document`. Assim o CPF/CNPJ não precisa mais ser pedido
a cada pagamento e não pode ser adulterado pela requisição do Cliente.

### Correção da tela vermelha do PIX

O diálogo que pedia CPF/CNPJ criava um `TextEditingController` temporário e o
descartava enquanto o `TextField` ainda participava da reconstrução da tela.
Esse fluxo foi removido. A tela de pagamento não cria mais controlador de texto
para o documento e abre o QR Code diretamente com o dado do perfil.

### Tela “Pagar motorista”

O card azul do valor foi removido. O total agora aparece sozinho, maior e
centralizado horizontalmente, respeitando os temas claro e escuro.

### PIX Copia e Cola

O botão passou a ser **Copiar e abrir Google Pay**:

1. copia o código PIX para a área de transferência;
2. tenta entregar o payload PIX diretamente à Carteira do Google pelo esquema `pix`;
3. usa o compartilhamento de texto como compatibilidade para versões que não
   aceitam o primeiro caminho;
4. abre a Carteira normalmente como fallback;
5. se o app não estiver instalado, abre sua página oficial na Play Store;
6. em todos os casos, mantém o código no clipboard.

A Carteira do Google oferece pagamento por chave, QR Code e Pix Copia e Cola
no Brasil, mas a abertura direta do fluxo depende da versão do aplicativo, da
conta vinculada e da instituição participante. Quando o sistema não aceitar o
payload automaticamente, o código já estará copiado para tocar em `Colar`.

### Google Pay para cartões online

A opção **Google Pay** aparece na seleção de cartões online quando a Stripe está
configurada. O checkout é aberto em uma aba segura do navegador e a corrida só
entra em busca depois que o webhook confirmar o pagamento.

A integração atual do Checkout Transparente do Mercado Pago no Brasil lista
cartão, PIX, boleto e débito virtual, mas não expõe um token Google Pay para ser
enviado ao endpoint de cartões já existente. Por isso o Google Pay foi
implementado como um segundo provedor opcional, mantendo Mercado Pago para PIX,
cartão digitado e cartão salvo.

A tabela `payment_transactions` continua sendo a fonte financeira única e agora
pode registrar `provider = stripe` ou `provider = mercado_pago`. Cancelamento,
sincronização, expiração e estorno usam automaticamente o provedor da transação.

## Versões

- App Cliente: `1.0.13+28`
- Backend de pagamentos: `10.16`
- Migration: `028_stage10_16_profile_tax_document.sql`

## Configurar Google Pay

Crie ou utilize uma conta Stripe e use primeiro as chaves de teste:

```powershell
npx supabase secrets set STRIPE_SECRET_KEY="sk_test_..." `
  --project-ref cfrhwerykoipspvuxsvh

npx supabase secrets set STRIPE_ENVIRONMENT="test" `
  --project-ref cfrhwerykoipspvuxsvh
```

No painel Stripe, crie um webhook apontando para:

```text
https://cfrhwerykoipspvuxsvh.supabase.co/functions/v1/stripe_payment_webhook
```

Eventos necessários:

```text
checkout.session.completed
checkout.session.async_payment_succeeded
checkout.session.async_payment_failed
checkout.session.expired
```

Copie o segredo `whsec_...` do endpoint:

```powershell
npx supabase secrets set STRIPE_WEBHOOK_SECRET="whsec_..." `
  --project-ref cfrhwerykoipspvuxsvh
```

Sem os dois secrets (`STRIPE_SECRET_KEY` e `STRIPE_WEBHOOK_SECRET`), Mercado
Pago continua funcionando normalmente e a opção Google Pay permanece oculta.
Isso evita concluir uma cobrança Stripe sem o webhook necessário para liberar
a busca por motorista.

## Publicação automática

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\deploy_hotfix_10_16.ps1
```

Para publicar sem abrir o Flutter:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\deploy_hotfix_10_16.ps1 `
  -FlutterAction none
```

Para publicar e gerar APK:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\deploy_hotfix_10_16.ps1 `
  -FlutterAction apk
```

## Publicação manual

```powershell
npx supabase link --project-ref cfrhwerykoipspvuxsvh
npx supabase db push

npx supabase functions deploy create_payment_checkout
npx supabase functions deploy stripe_payment_webhook --no-verify-jwt
npx supabase functions deploy stripe_payment_return --no-verify-jwt
npx supabase functions deploy refund_payment
npx supabase functions deploy cancel_ride
npx supabase functions deploy expire_ride
```

Depois recompile o app Cliente:

```powershell
cd apps\client_app
fvm flutter clean
fvm flutter pub get
fvm flutter run
```

APK:

```powershell
fvm flutter build apk --release
```

Não é necessário recompilar o app Motorista ou o Painel Administrativo.

## Testes mínimos

### Cadastro e perfil

1. Cadastre uma conta nova com CPF válido.
2. Repita com CNPJ válido.
3. Confirme a máscara durante a digitação.
4. Abra `Conta → Dados pessoais`.
5. Confirme que o documento aparece formatado com ícone de cadeado e não abre
   edição.
6. Em uma conta antiga, cadastre o documento uma vez e confirme que depois fica
   bloqueado.

### PIX

1. Solicite corrida online pré-paga por PIX.
2. Confirme que não é solicitado CPF/CNPJ.
3. Gere o QR Code e confirme que a tela abre sem exceção vermelha.
4. Toque em `Copiar e abrir Google Pay`.
5. Confirme que o código permanece no clipboard e o Google Wallet/Pay é aberto.

### Pagar motorista

1. Finalize uma corrida física/pós-paga.
2. Abra a tela de pagamento.
3. Confirme que o valor aparece grande e centralizado, sem card azul.

### Google Pay

1. Configure os secrets Stripe de teste e o webhook.
2. Solicite uma corrida com cartão online pré-pago.
3. Escolha `Google Pay`.
4. Conclua o checkout usando um método de teste elegível.
5. Confirme no log `[RiderX Payments 10.16]`.
6. Confirme que a busca por motorista começa somente depois do webhook.
7. Cancele uma corrida paga e valide o estorno pela mesma transação Stripe.
