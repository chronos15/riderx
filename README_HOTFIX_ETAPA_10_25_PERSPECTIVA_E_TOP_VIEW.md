# Rider X — Hotfix 10.25: perspectiva de navegação e top view do passageiro

Este hotfix ajusta a perspectiva do modo de navegação do Motorista e separa a
experiência de acompanhamento do passageiro durante a corrida.

## Motorista

- Inclinação da câmera aumentada de 56° para 60°.
- Ponto focal ampliado para 32–54 metros à frente, conforme a velocidade.
- Veículo fica um pouco maior, mantendo tamanho fixo na tela.
- Câmera continua orientada pela rua/heading de deslocamento.
- Ícone do veículo usa o magnetômetro apenas para a orientação visual.
- Dentro de um corredor de 30 metros da rota, o veículo permanece apontando para
  a parte superior da tela, como em navegadores dedicados.
- Ao sair mais de 30 metros da polyline, a câmera deixa de obedecer ao segmento
  da rota e passa a usar o heading real do deslocamento. Enquanto a câmera gira
  suavemente, o veículo mostra a orientação física real do aparelho.
- Entrar em estacionamento, lote ou realizar um desvio não mantém o veículo
  preso artificialmente à direção da polyline.

## Cliente

Quando a corrida muda para `in_progress`:

- a visão passa para top view;
- mapa permanece com norte para cima;
- inclinação e rotação de navegação são removidas;
- a câmera acompanha a posição interpolada do motorista;
- o carro gira no mapa conforme o bearing recebido em tempo real;
- o passageiro vê o veículo andando, mas não recebe uma interface de navegação.

Antes do embarque, o acompanhamento da chegada do Motorista mantém o modo já
existente.

## Versões

- Cliente: `1.0.20+35`
- Motorista: `1.0.9+24`
- Banco e Edge Functions: sem alterações

## Aplicação

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_25_navigation_perspective.ps1
```

Executar o Motorista:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_25_navigation_perspective.ps1 `
  -FlutterAction driver
```

Executar o Cliente:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_25_navigation_perspective.ps1 `
  -FlutterAction client
```

Gerar os dois APKs:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_25_navigation_perspective.ps1 `
  -FlutterAction apk
```

Não é necessário executar `supabase db push` nem publicar Edge Functions.
