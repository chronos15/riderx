# RiderX Etapa 10.43 — Regressão automatizada

A suíte possui duas camadas:

1. **Contratos:** sempre executáveis, sem banco e sem efeitos colaterais.
2. **E2E:** cria usuários, motoristas, região, corrida e agenda em Supabase local ou projeto remoto exclusivo de testes.

Os testes E2E nunca devem apontar para produção. Uma URL remota exige três confirmações explícitas e um marcador sem termos como `prod`, `production` ou `live`.

## Contratos

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\run_regression_10_43.ps1 -Mode contracts
```

## Supabase local

Requer Docker e Supabase CLI:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\run_regression_10_43.ps1 -Mode local
```

O script executa `supabase start`, `supabase db reset`, obtém as chaves locais, roda os testes e preserva os logs em `artifacts/regression`.

## Projeto remoto exclusivo de testes

Crie `tests/regression/.env` a partir do exemplo e configure:

```text
RIDERX_E2E_ALLOW_REMOTE=true
RIDERX_E2E_CONFIRM_DESTRUCTIVE=RIDERX_TEST_PROJECT_ONLY
RIDERX_E2E_PROJECT_MARKER=riderx-homologacao
```

Depois:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\run_regression_10_43.ps1 -Mode remote
```

## Cobertura

- Escalada de perfil e autoaprovação.
- Proteção de motorista, veículo e documento.
- Criação de corrida.
- Duplo aceite concorrente.
- Idempotência do aceite vencedor.
- Restauração após reinício.
- Chegada, embarque, GPS e finalização.
- Localização atrasada.
- Histórico.
- Agendamento e cancelamento.
- Contratos Stripe, estorno, navegação e segurança.
- Alteração de rota, revisão, cobrança adicional e estorno.

A camada estática possui 22 contratos e não altera dados.
