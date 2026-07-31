# Status de validação — Rider X 10.46.6

## Aprovado neste ambiente

- 121 verificações estruturais, de segurança e de cenários.
- 14 arquivos TypeScript/TSX transpilados sem erro sintático.
- Imports locais das Edge Functions resolvidos.
- Ordem transacional de estornos validada: a reversão ocorre antes da gravação do valor estornado.
- RPCs idempotentes verificadas para carteira, repasses enviados, repasses pendentes e retries.
- Delimitadores dos scripts PowerShell e fontes alteradas verificados.
- Aplicação do pacote simplificado e integridade dos ZIPs são verificadas durante o empacotamento.

## Limitações do ambiente de geração

- A build completa do painel não foi executada porque o registry npm interno retornou HTTP 404 para `@supabase/supabase-js@2.57.4`.
- Flutter/Dart não estão instalados neste ambiente, portanto `flutter analyze` e APKs não foram executados aqui.
- A homologação remota no Asaas Sandbox não foi executada porque as credenciais, JWTs e registros de teste do projeto não estão disponíveis neste ambiente.

Use `scripts/test_financial_flow_10_46_6.ps1` no ambiente do projeto para executar a prova real de Pix, webhook, cobrança complementar, carteira, estorno e conciliação, gerando evidência JSON.
