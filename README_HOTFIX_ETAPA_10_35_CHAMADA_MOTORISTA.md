# RiderX — Hotfix 10.35

## Chamada do motorista com janela iniciada após apresentação

Este hotfix substitui o painel antigo de oferta por um card flutuante sobre o mapa, seguindo o padrão visual solicitado:

- preço em destaque;
- categoria RiderX e selo Exclusivo;
- distância/tempo até o embarque;
- origem, duração/distância da viagem e destino;
- forma de pagamento;
- botão Aceitar com progresso contínuo em 60 FPS;
- feedback sonoro e tátil quando a chamada aparece;
- botão X para pausar e procurar outra chamada.

## Regra principal do contador

A oferta não recebe mais `visible_until` quando é criada. A janela é iniciada pela RPC `present_driver_offer_rpc` somente depois do primeiro frame em que o card foi renderizado no app do motorista.

Assim, atraso de Realtime, polling, rede ou montagem da tela não consome o tempo do motorista.

A migration também torna a apresentação idempotente: reconstruções do Flutter não reiniciam o contador da mesma oferta.

## Entrega mais confiável

- Realtime permanece como fonte principal.
- Polling de recuperação foi reduzido de 5 para 2 segundos.
- Ofertas ainda não apresentadas não expiram por tempo de transporte.
- O aceite fica bloqueado por poucos milissegundos até o servidor confirmar a abertura da janela.
- O servidor rejeita aceite sem apresentação ou depois da expiração.

## Publicação obrigatória

```powershell
npx supabase db push
```

Não é necessário publicar Edge Functions para este hotfix.

## Executar

```powershell
cd apps\driver_app
flutter clean
flutter pub get
flutter run
```

Ou:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_35_offer_card.ps1 `
  -Action run
```
