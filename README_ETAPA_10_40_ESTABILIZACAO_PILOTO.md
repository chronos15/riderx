# RiderX — Etapa 10.40

## Estabilização, testes e preparação para piloto

Esta etapa congela novas funcionalidades para tornar a base atual previsível, auditável e segura para um piloto controlado.

## O que foi aplicado

### Android e release

- O release dos apps Cliente e Motorista não usa mais a assinatura de debug.
- `android/key.properties` passa a ser obrigatório para tarefas release.
- Foram adicionados modelos `key.properties.example` separados por app.
- As Activities Mapbox nativas do Motorista foram fixadas em retrato.
- As três `MainActivity` conflitantes do Motorista foram consolidadas em uma única classe dentro de `com.insiders.riderxdriver`.
- O app Motorista passou a ter configuração ProGuard explícita.

### Inicialização resiliente

- Cliente e Motorista agora mostram uma tela amigável quando `.env`, Supabase, Mapbox ou outro serviço essencial falhar durante o bootstrap.
- A inicialização não deve mais terminar em tela vermelha ou branca por erro de configuração.

### Testes e qualidade

- Os testes padrão do contador foram removidos.
- Foram adicionados testes reais dos componentes `AppButton` e `EmptyState` nos dois apps.
- `flutter_lints` e `analysis_options.yaml` foram adicionados.
- Dependências diretas foram fixadas em versões exatas.
- Foi criado um validador estático que verifica assinatura, orientação, packages Android, RLS, Stripe-only, filtro GPS e testes.
- Foi criado um workflow de CI para Flutter, painel administrativo, Edge Functions e validações estáticas.

### Supabase e cobrança

A migration `033_stage10_40_stability_pilot.sql`:

- cria uma função de distância filtrada para cobrança;
- descarta pares de GPS com baixa precisão, intervalo excessivo, salto ou velocidade implausível;
- redefine `finish_ride_rpc` para usar a distância filtrada;
- normaliza o provedor online para `stripe`;
- normaliza pagamentos físicos para `driver_physical`;
- remove atribuições residuais a `mercado_pago` em solicitações e corridas existentes;
- preserva a confirmação física pelo motorista.

### Cotação autoritativa

A Edge Function `request_ride` agora consulta Mapbox Directions no servidor e utiliza exclusivamente a distância e duração retornadas pelo servidor para formar a tarifa. Os valores enviados pelo Flutter deixam de participar da cobrança.

## Aplicação

Na raiz do projeto:

```powershell
npx supabase login
npx supabase link --project-ref SEU_PROJECT_REF
npx supabase secrets set MAPBOX_ACCESS_TOKEN="pk.SEUTOKEN"
npx supabase db push
npx supabase functions deploy request_ride
```

A função `finish_ride` não mudou nesta etapa, mas pode ser republicada junto para garantir uma implantação consistente:

```powershell
npx supabase functions deploy finish_ride
```

## Validar localmente

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\verify_stage_10_40.ps1
```

Sem Flutter ou Node instalados, execute somente a validação estática:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\verify_stage_10_40.ps1 -SkipFlutter -SkipAdmin
```

## Gerar arquivos de lock

O ambiente utilizado para montar esta entrega não conseguiu acessar o registry npm, portanto os lockfiles não puderam ser materializados aqui. As dependências diretas foram fixadas, e o script abaixo gera os lockfiles no computador de desenvolvimento com acesso à internet:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\generate_lockfiles_stage_10_40.ps1
```

Depois, versione:

- `apps/client_app/pubspec.lock`
- `apps/driver_app/pubspec.lock`
- `apps/admin_panel/package-lock.json`

## Configurar assinatura release

Para cada app, copie:

```text
android/key.properties.example
```

para:

```text
android/key.properties
```

Configure o caminho do `.jks`, alias e senhas. Os arquivos reais já estão protegidos pelo `.gitignore`.

Build:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\build_release_stage_10_40.ps1 -App both -Format appbundle
```

## Versões

- Cliente: `1.0.23+38`
- Motorista: `1.0.16+32`
- Painel Admin: `1.0.1`

## Critérios antes do piloto

Não iniciar o piloto enquanto houver falha em:

1. `flutter analyze`.
2. `flutter test`.
3. Build debug dos dois apps no CI.
4. Build do painel.
5. Migration 033 em homologação.
6. Teste de corrida online Stripe completo.
7. Teste de corrida física completo.
8. Assinatura release oficial.
