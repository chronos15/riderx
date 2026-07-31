# RiderX — Hotfix 10.15: cartão, PIX estável e pré-pagamento abandonado

Este hotfix corrige três falhas do fluxo de pagamento do app Cliente.

## Problemas corrigidos

1. Ao tocar em **Salvar cartão**, o formulário mostrava `[object Object]` e não
   informava qual dado tinha sido recusado.
2. O QR Code PIX piscava enquanto o contador e a sincronização do pagamento
   atualizavam a tela.
3. Uma intenção de corrida online pré-paga, ainda não paga e sem motorista,
   era restaurada ao abrir novamente o aplicativo.

## Causa do cartão

Os Secure Fields do Mercado Pago devolvem erros estruturados, incluindo listas
ou objetos com `message`, `cause` e `errorMessages`. A tela convertia qualquer
objeto diretamente para texto, produzindo `[object Object]`.

Além disso, a Carteira exigia que a consulta de bandeira terminasse antes de
salvar o cartão. Essa consulta é necessária para um pagamento imediato, mas não
é necessária para associar um token seguro à Carteira.

## Correções do cartão

- normaliza recursivamente erros do SDK e do Supabase;
- traduz erros de número, validade, CVV e documento;
- valida o token antes de fechar o formulário;
- impede envio duplicado ao tocar várias vezes no botão;
- monitora `validityChange` dos três Secure Fields;
- permite salvar na Carteira mesmo se a consulta auxiliar de bandeira falhar;
- mantém a exigência de bandeira/emissor/parcelas no pagamento imediato;
- impede chamada ao backend com token vazio.

## Correções do PIX

- o Base64 do QR Code é decodificado apenas quando o código muda;
- o `MemoryImage` permanece em cache;
- a imagem está isolada por `RepaintBoundary`;
- somente o pequeno contador regressivo é reconstruído a cada segundo;
- respostas idênticas do polling/realtime não recompõem a tela inteira;
- a imagem usa `gaplessPlayback` para não desaparecer entre frames.

## Pré-pagamento abandonado

Na inicialização do app Cliente, uma solicitação é descartada automaticamente
somente quando todas as condições abaixo são verdadeiras:

- status `awaiting_payment`;
- pagamento ainda não aprovado;
- nenhuma corrida/motorista criado;
- canal online e momento pré-pago.

Se já existir uma cobrança PIX/cartão pendente no Mercado Pago, o backend tenta
cancelá-la antes de encerrar a solicitação. Caso o pagamento seja aprovado no
mesmo instante, a limpeza é interrompida e o estado pago permanece disponível.

## Versões

- Cliente: `1.0.12+27`
- Backend de pagamentos: `10.15`

## Publicação

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\deploy_hotfix_10_15.ps1
```

Para apenas publicar o backend e não iniciar o Flutter:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\deploy_hotfix_10_15.ps1 -FlutterAction none
```

Para publicar e gerar APK:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\deploy_hotfix_10_15.ps1 -FlutterAction apk
```

Execução manual:

```powershell
npx supabase link --project-ref cfrhwerykoipspvuxsvh
npx supabase functions deploy create_payment_checkout --project-ref cfrhwerykoipspvuxsvh

cd apps\client_app
fvm flutter clean
fvm flutter pub get
fvm flutter run
```

Não é necessário executar `npx supabase db push`.

## Teste mínimo

### Cartão

1. Abra `Carteira > Adicionar cartão`.
2. Teste número, validade ou CVV incompleto e confirme a mensagem legível.
3. Preencha um cartão de teste completo.
4. Toque uma vez em `Salvar cartão`.
5. Confirme que o cartão aparece na Carteira.

### PIX

1. Solicite pagamento online pré-pago por PIX.
2. Gere o QR Code.
3. Aguarde pelo menos 20 segundos.
4. Confirme que somente o contador muda e que a imagem não pisca.

### Restauração

1. Inicie uma solicitação online pré-paga.
2. Não conclua o pagamento.
3. Feche completamente o aplicativo.
4. Abra novamente.
5. Confirme que a intenção não paga foi removida e a Home está livre para uma
   nova solicitação.
