# Hotfix etapa 9.1 — loading, skeleton e shimmer

## Alterações

- O botão `Confirmar rota` agora:
  - bloqueia toques repetidos durante o processamento;
  - fecha o teclado antes de confirmar;
  - exibe indicador de progresso e o texto `Confirmando...`;
  - mantém o estado de carregamento até a conclusão real da ação.
- A busca de origem e destino mostra skeletons enquanto consulta os locais.
- As categorias e tarifas usam skeletons no lugar do indicador circular isolado.
- As principais páginas assíncronas dos apps Cliente e Motorista agora exibem
  skeletons com shimmer compatíveis com os layouts finais.
- O shimmer se adapta automaticamente aos temas claro e escuro.
- Indicadores pequenos foram mantidos somente em ações pontuais, como salvar,
  enviar, atualizar ou anexar arquivos.

## Telas cobertas

### Cliente

- Planejamento e confirmação de rota
- Autocomplete de origem e destino
- Categorias e tarifas
- Histórico e atividade
- Detalhes da corrida
- Carteira e formas de pagamento
- Suporte
- Central de segurança
- Preferências de notificação
- Rastreamento público compartilhado
- Motivos de cancelamento

### Motorista

- Histórico
- Avaliações
- Ganhos
- Veículos
- Documentos
- Edição do perfil
- Configurações
- Caixa de entrada e suporte
- Motivos de cancelamento

## Versões

- Cliente: `0.9.1+14`
- Motorista: `0.9.1+13`
