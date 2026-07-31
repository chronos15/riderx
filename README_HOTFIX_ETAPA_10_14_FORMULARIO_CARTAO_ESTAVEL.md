# RiderX — Hotfix 10.14: formulário de cartão estável e temático

Este hotfix revisa integralmente a tela de cartão do app Cliente.

## Problemas corrigidos

- teclado piscando ao focar número, validade ou CVV;
- tela sendo reposicionada repetidamente durante a animação do teclado;
- campos seguros do Mercado Pago renderizados com fundo branco;
- número, validade e CVV excessivamente altos;
- formulário desproporcional em aparelhos menores;
- cartão de pré-visualização ocupando espaço demais antes dos campos.

## Causa

O Hotfix 10.13 combinava três mecanismos concorrentes:

1. Hybrid Composition no WebView Android;
2. alteração dinâmica de `windowSoftInputMode`;
3. listener de `visualViewport.resize` executando `window.scrollTo`.

Durante a abertura do teclado, esses mecanismos redimensionavam e reposicionavam
a mesma tela repetidamente. Além disso, o `CardForm` aplicava estilos próprios aos
iframes seguros, o que podia produzir áreas brancas incompatíveis com o tema.

## Correção

- usa Texture Layer Hybrid Composition no Android;
- remove a alteração dinâmica de `windowSoftInputMode`;
- remove todos os listeners de `visualViewport`;
- mantém somente um `scrollIntoView` pontual ao receber foco;
- substitui `mp.cardForm` por Secure Fields via `mp.fields.create`;
- aplica cor de texto e placeholder diretamente nos campos seguros;
- mantém os containers dos iframes transparentes;
- reduz os Secure Fields para 46 px;
- reduz as linhas principais para 78–84 px;
- reduz cartão, cabeçalho, autofill e espaçamentos verticais;
- mantém tokenização, bandeira, emissor, parcelas, CPF/CNPJ e cartão salvo.

## Versões

- Cliente: `1.0.11+26`
- Backend: permanece `10.11`

## Execução

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\run_hotfix_10_14_client.ps1
```

Manual:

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

## Publicação

Não é necessário executar `supabase db push` nem publicar Edge Functions.
Somente o app Cliente precisa ser recompilado e reinstalado.

## Teste

1. Abra `Carteira > Adicionar cartão`.
2. Toque várias vezes em número, nome, validade, CVV e CPF/CNPJ.
3. Alterne rapidamente entre os campos.
4. Confirme que o teclado abre sem piscar.
5. Confirme que o campo focado permanece visível.
6. Confirme que os campos seguem o tema escuro/claro do RiderX.
7. Teste cartão novo e CVV de cartão salvo.
8. Confirme a criação do token e o pagamento normalmente.
