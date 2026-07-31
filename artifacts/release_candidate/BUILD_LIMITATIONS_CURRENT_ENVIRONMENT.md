# Limitações da validação executada nesta entrega

- Flutter e Dart não estão instalados no ambiente de preparação.
- O registry npm disponível não contém `@supabase/supabase-js` e outras dependências públicas do painel.
- O build Android depende de `MAPBOX_DOWNLOADS_TOKEN` e keystores que não devem ser incluídos na entrega.

Consequentemente, foram executadas validações estruturais, hashes de preservação, sintaxe dos scripts e regressões existentes. O Quality Gate e o workflow manual incluídos são responsáveis pelos builds reais em ambiente autorizado.
