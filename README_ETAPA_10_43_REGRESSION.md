# RiderX — Etapa 10.43

## Testes automatizados de regressão

Esta etapa adiciona uma barreira de qualidade sobre o Release Candidate 10.42 RC1.1 sem modificar telas, controllers, serviços de corrida, navegação, pagamentos, Supabase ou componentes do painel.

## Camadas

### Contratos estáticos

Validam diretamente o código consolidado de:

- proteção de `role` e `status`;
- proteção de aprovação e localização do motorista;
- aprovação de veículos e documentos;
- aceite concorrente e idempotente;
- restauração da corrida ativa;
- agendamentos;
- descarte de GPS atrasado ou fora de ordem;
- finalização antecipada;
- normalização Stripe;
- idempotência e persistência financeira;
- alteração de origem/destino com revisão monotônica;
- cobrança adicional e estorno de alteração de rota.

### Testes Flutter

Foram acrescentados testes de regressão para:

- restauração de corrida agendada;
- passageiro diferente do titular;
- revisão de rota;
- pagamento híbrido;
- valores numéricos recebidos como texto;
- embarque, segurança e finalização antecipada no Driver.

### E2E de backend

A suíte cria dados temporários com prefixo `e2e_` e verifica:

1. Cliente não consegue se tornar administrador.
2. Motorista não consegue se autoaprovar.
3. Veículo e documento enviados pelo motorista ficam pendentes.
4. Cliente solicita corrida.
5. Dois motoristas tentam aceitar simultaneamente.
6. Somente um motorista vence.
7. Repetição do aceite vencedor é idempotente.
8. Cliente restaura a corrida depois de reiniciar.
9. Motorista chega, valida embarque, envia GPS e finaliza.
10. Localização atrasada é ignorada.
11. Histórico registra a corrida.
12. Agendamento aparece no histórico e pode ser removido.
13. Reconexão restaura a corrida ativa pela fonte segura do backend.

## Segurança operacional

Os E2E destrutivos executam automaticamente apenas contra:

- `localhost`;
- `127.0.0.1`;
- `host.docker.internal`.

Projeto remoto exige simultaneamente:

```text
RIDERX_E2E_ALLOW_REMOTE=true
RIDERX_E2E_CONFIRM_DESTRUCTIVE=RIDERX_TEST_PROJECT_ONLY
RIDERX_E2E_PROJECT_MARKER=riderx-homologacao
```

Marcadores contendo `prod`, `production` ou `live` são bloqueados.

## Execução recomendada

### Validação sem banco

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_regression_10_43.ps1 `
  -Mode contracts
```

### Supabase local

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_regression_10_43.ps1 `
  -Mode local
```

O modo local executa `supabase start`, `supabase db reset`, importa as chaves locais e encerra o ambiente ao final.

## Arquivos de saída

```text
artifacts/regression/VALIDATION_RESULT.json
artifacts/regression/LAST_RUN.json
artifacts/regression/contracts.log
artifacts/regression/e2e-local.log
```


## Resultado estrutural desta entrega

- 22 testes de contrato Node aprovados.
- 53 verificações estruturais aprovadas.
- 268 arquivos funcionais preservados por SHA-256.
- Testes E2E e Flutter preparados para execução na máquina de desenvolvimento/CI.

## Observação sobre o pacote completo desta entrega

O Gate 10.42 foi concluído na máquina do desenvolvedor depois do último projeto enviado ao chat. Por isso, os `pubspec.lock`, `package-lock.json`, manifesto dos lockfiles e wrappers Gradle atualizados localmente não puderam ser incorporados automaticamente ao ZIP completo desta resposta.

Para preservar o RC que já passou no Gate estrito, aplique preferencialmente o **pacote simplificado** sobre a pasta validada na sua máquina. Caso use o pacote completo como nova base, execute novamente `scripts/generate_lockfiles_10_42.ps1` antes do Gate estrito.
