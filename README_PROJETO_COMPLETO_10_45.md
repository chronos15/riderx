# Projeto completo — Rider X 10.45

Este pacote contém o código completo até a Etapa 10.45 e não inclui `.env`, keystores, `key.properties`, `node_modules` ou builds.

Ao abrir em uma nova pasta:

1. Copie os `.env` a partir dos exemplos.
2. Execute `scripts/generate_lockfiles_10_42.ps1`.
3. Configure `MAPBOX_DOWNLOADS_TOKEN` externamente.
4. Configure assinaturas Android.
5. Execute o Quality Gate 10.45.
6. Execute `scripts/deploy_stage_10_45.ps1 -Action all`.
7. Faça o teste E2E local antes de ativar a carteira.

A migration é aditiva e a carteira pode ser desligada globalmente para rollback operacional.
