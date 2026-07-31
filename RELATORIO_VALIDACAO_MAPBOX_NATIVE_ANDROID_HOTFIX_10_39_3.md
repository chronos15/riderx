# Relatório de validação — Mapbox Native Android Hotfix 10.39.3

## Escopo

Correção isolada da navegação nativa Android no app Motorista:

- polyline piscando;
- demora para a primeira rota aparecer;
- seta pequena;
- seta ocasionalmente apontando para o lado oposto.

## Alterações verificadas

1. `RiderXNavigationActivity.kt`
   - rota solicitada imediatamente usando `initialOrigin` quando disponível;
   - fallback reduzido de 5 s para 2 s;
   - última polyline preservada em transições vazias do `RoutesObserver`;
   - renderização serializada por `Mutex` e protegida por revisão;
   - deduplicação de conjuntos de rotas com os mesmos IDs/ordem;
   - `PuckBearing.COURSE` habilitado;
   - escala da seta entre 1.12 e 1.52 conforme o zoom.

2. Isolamento
   - nenhum arquivo do app Cliente foi alterado;
   - nenhum arquivo do painel Admin foi alterado;
   - nenhum arquivo Supabase/SQL/Edge Function foi alterado;
   - nenhum fluxo de corrida ou pagamento foi alterado.

## Validações executadas

- comparação do projeto completo com o Hotfix 10.39.2;
- inspeção estrutural do arquivo Kotlin;
- verificação dos imports e chamadas novas;
- geração e reaplicação do patch ZIP sobre uma cópia limpa;
- comparação SHA-256 do arquivo funcional após reaplicação;
- teste de integridade dos arquivos ZIP.

## Limitação do ambiente

A compilação Android completa não foi executada neste ambiente porque não há Flutter/Android SDK configurado nem o token secreto Mapbox `Downloads:Read`. O código utiliza APIs documentadas do Maps/Navigation SDK compatível com a integração 3.27.0 já presente no projeto.
