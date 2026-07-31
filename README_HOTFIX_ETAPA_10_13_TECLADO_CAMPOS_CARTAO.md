# Rider X — Hotfix 10.13: teclado estável e campos seguros ampliados

Este hotfix corrige a instabilidade visual do formulário de cartão no Android,
principalmente ao abrir o teclado dentro dos Secure Fields do Mercado Pago.
Também amplia a área útil de número, validade e código de segurança.

## Causa

A tela combinava três comportamentos que disputavam o redimensionamento da
janela ao mesmo tempo:

- `adjustResize` da Activity Android;
- redimensionamento automático do `Scaffold`;
- WebView com campos PCI do Mercado Pago renderizados em iframes.

Quando o teclado aparecia, a Activity, o Flutter e a página HTML recalculavam a
altura em sequência. Em alguns aparelhos isso provocava cortes, pulos de scroll
e a tela piscando. Os iframes também estavam sendo invertidos por filtro CSS no
tema escuro, aumentando o custo de recomposição gráfica.

## Correções

- Usa Hybrid Composition explicitamente apenas no WebView de cartão Android.
- Altera temporariamente a janela para `adjustNothing` enquanto o formulário
  estiver aberto.
- Restaura `adjustResize` automaticamente ao fechar a tela.
- Impede o `Scaffold` de disputar o espaço do teclado no Android.
- Mantém o campo ativo visível com `visualViewport` e scroll sem animação.
- Remove o filtro CSS aplicado aos iframes seguros.
- Aplica cor, fonte e altura diretamente pela API de estilos dos Secure Fields.
- Aumenta número, validade e CVV para 56 px de altura útil.
- Aumenta as linhas do formulário para evitar labels e conteúdo truncados.
- Mantém autofill do Google, tokenização e regras de pagamento existentes.
- Aplica o mesmo tratamento à confirmação de cartão salvo.

## Arquivos alterados

```text
apps/client_app/lib/views/home/transparent_card_page.dart
apps/client_app/android/app/src/main/kotlin/com/insiders/riderx/MainActivity.kt
apps/client_app/pubspec.yaml
apps/client_app/pubspec.lock
scripts/run_hotfix_10_13_client.ps1
```

## Publicação

Este hotfix altera somente o app Cliente. Não há migration SQL nem Edge
Function nova.

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\run_hotfix_10_13_client.ps1
```

Manual com FVM:

```powershell
cd apps\client_app
fvm flutter clean
fvm flutter pub get
fvm flutter run
```

Para gerar APK:

```powershell
fvm flutter build apk --release
```

Sem FVM, substitua `fvm flutter` por `flutter`.

Não execute:

```powershell
npx supabase db push
npx supabase functions deploy
```

## Teste mínimo

1. Abra **Carteira → Adicionar cartão**.
2. Toque várias vezes em número, validade, CVV e nome.
3. Confirme que o teclado abre sem piscar a tela.
4. Alterne entre os campos com o teclado aberto.
5. Confirme que número, validade e CVV possuem altura confortável.
6. Role a tela com o teclado aberto e confirme que o campo ativo permanece
   visível.
7. Feche a tela e teste outro formulário nativo do app para confirmar que o
   comportamento normal `adjustResize` foi restaurado.
8. Teste também um cartão salvo, informando CVV e CPF.

## Versão

- Cliente: `1.0.10+25`
- Backend de pagamentos: permanece `10.11`
