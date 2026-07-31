# Rider X — Hotfix 10.12: formulário premium de cartão e preenchimento automático

Este hotfix aplica ao app Cliente a nova interface de cartão aprovada para a
Carteira, preservando o Checkout Transparente e os Secure Fields do Mercado
Pago.

## O que foi alterado

- Nova tela premium para adicionar cartão, inspirada no layout aprovado.
- Tema RiderX claro e escuro, com preto/grafite e azul como destaque.
- Pré-visualização visual do cartão com nome do titular atualizado em tempo real.
- Campos agrupados para número, nome, validade e código de segurança.
- CPF/CNPJ e opções de parcelamento mantidos no fluxo funcional.
- Tela de uso de cartão salvo redesenhada no mesmo padrão.
- Estado de carregamento compatível com o novo layout.
- Erros exibidos em banner flutuante, sem destruir o formulário preenchido.
- Botão de preenchimento automático do Google no Android.
- Campos com hints `cc-number`, `cc-name`, `cc-exp` e `cc-csc` para o serviço de
  autofill do sistema.
- Mantém número, validade e CVV dentro dos Secure Fields do Mercado Pago.

## Sobre o Google Pay

O botão **Autopreencher com Google Pay** aciona o campo seguro do cartão para
que o Android ofereça cartões armazenados no serviço de preenchimento
automático do Google, quando essa opção estiver habilitada no aparelho.

Ele não transforma o Google Pay em um segundo gateway e não extrai os dados do
cartão para o Flutter. A Google Pay API entrega tokens de pagamento ao gateway,
não o PAN/CVV bruto para preencher outro checkout. Por isso, o projeto mantém a
tokenização do Mercado Pago e usa o autofill nativo do Android.

A exibição da sugestão depende de:

1. Android 8 ou superior para suporte completo ao Autofill Framework.
2. Google definido como serviço de preenchimento automático do aparelho.
3. Um cartão elegível salvo na Conta Google/Google Wallet.
4. WebView do sistema e Google Play Services atualizados.

Se a folha do Google não aparecer ao tocar no atalho, o usuário ainda pode
tocar diretamente no campo **Número do cartão** para solicitar as sugestões.

## Arquivos alterados

```text
apps/client_app/lib/views/home/transparent_card_page.dart
apps/client_app/pubspec.yaml
docs/ui_referencia_cartao_10_12.png
```

## Publicação

Este hotfix altera somente o app Cliente. Não há migration SQL nem Edge
Function nova.

```powershell
cd apps\client_app
fvm flutter clean
fvm flutter pub get
fvm flutter run
```

Sem FVM:

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter run
```

Para gerar APK de teste:

```powershell
fvm flutter build apk --release
```

Não execute `supabase db push` e não publique funções Supabase para este
hotfix.

## Teste mínimo

1. Abra **Carteira → Adicionar cartão**.
2. Confira o layout no tema claro e escuro.
3. Toque em **Autopreencher com Google Pay** no Android.
4. Selecione um cartão sugerido pelo Google, quando disponível.
5. Verifique o preenchimento dos campos seguros.
6. Cadastre um cartão de homologação do Mercado Pago.
7. Confirme que o cartão aparece na Carteira.
8. Inicie uma corrida e teste um cartão novo.
9. Teste também um cartão salvo, informando novamente CVV e CPF.

## Versão

- Cliente: `1.0.9+24`
- Backend de pagamentos: permanece `10.11`
