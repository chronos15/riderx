# Rider X — Hotfix 10.11: gestão da Carteira

Este hotfix completa a tela **Carteira → Formas de pagamento** do app Cliente.

## O que foi corrigido

- Permite excluir PIX, Dinheiro e cartões salvos.
- Cartões são removidos no Mercado Pago e depois no banco local.
- Caso o cartão já não exista no Mercado Pago, a referência local antiga é limpa.
- Permite definir qualquer forma como padrão.
- Garante somente uma forma padrão por usuário.
- Ao excluir a forma padrão, a forma restante mais recente assume automaticamente.
- A Home carrega o padrão da Carteira ao abrir o app.
- Ao voltar da Carteira, a forma escolhida é atualizada imediatamente na viagem.
- PIX e cartão padrão usam pré-pagamento online.
- Dinheiro padrão usa pós-pagamento físico.
- O cartão padrão aparece primeiro e identificado na tela de pagamento.
- Remove duplicidades antigas de PIX e Dinheiro.
- Impede novas duplicidades desses métodos.

## Arquivos principais

```text
apps/client_app/lib/views/home/payment_methods_page.dart
apps/client_app/lib/views/home/client_home_page.dart
apps/client_app/lib/views/home/payment_receipt_page.dart
apps/client_app/lib/services/ride_service.dart
apps/client_app/pubspec.yaml
supabase/functions/create_payment_checkout/index.ts
supabase/migrations/027_stage10_11_payment_method_management.sql
scripts/deploy_hotfix_10_11.ps1
```

## Publicação do backend

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\deploy_hotfix_10_11.ps1
```

Ou manualmente:

```powershell
npx supabase link --project-ref cfrhwerykoipspvuxsvh
npx supabase db push
npx supabase functions deploy create_payment_checkout --project-ref cfrhwerykoipspvuxsvh
```

A migration aplicada é:

```text
027_stage10_11_payment_method_management.sql
```

Não é necessário alterar secrets do Mercado Pago.

## Atualização do app Cliente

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

Para gerar o APK:

```powershell
fvm flutter build apk --release
```

Versão do Cliente: `1.0.8+23`.

Não é necessário recompilar o app Motorista nem o Painel Admin.

## Teste mínimo

1. Abra **Conta → Carteira**.
2. Adicione PIX, Dinheiro e um cartão de teste.
3. Toque em uma forma não padrão e confirme que ela recebe o selo **Padrão**.
4. Volte para a Home e monte uma nova viagem.
5. Confirme que a forma padrão foi selecionada automaticamente.
6. Volte à Carteira e exclua uma forma não padrão.
7. Exclua a forma padrão e confirme que outra forma assume automaticamente.
8. Exclua um cartão e confirme que ele desaparece também ao abrir o pagamento da corrida.
9. Confirme que PIX e Dinheiro não aparecem duplicados após serem adicionados novamente.

## Observações

- Um pagamento já iniciado não é alterado quando o padrão da Carteira muda.
- A configuração padrão vale somente para novas solicitações.
- Excluir um cartão exige que as credenciais da Carteira configuradas no Hotfix 10.10 continuem válidas.
