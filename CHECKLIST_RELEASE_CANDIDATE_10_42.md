# Checklist — RiderX 10.42 RC1

- [ ] Backup e tag do Hotfix 10.41 preservados.
- [ ] Flutter/FVM 3.38.6 instalado.
- [ ] Node 22.16.0, npm 10.9.2 e Java 21 instalados.
- [ ] `generate_lockfiles_10_42.ps1` executado e commitado.
- [ ] `.env` Cliente, Motorista e Admin configurados somente com chaves públicas.
- [ ] `MAPBOX_DOWNLOADS_TOKEN` configurado fora do repositório.
- [ ] `verify_release_candidate_10_42.ps1 -StrictLockfiles` aprovado.
- [ ] `flutter analyze` e `flutter test` aprovados nos dois apps.
- [ ] `npm run check` aprovado no painel.
- [ ] Keystores oficiais e `key.properties` configurados localmente/CI.
- [ ] Workflow `RiderX Quality Gate` aprovado.
- [ ] Workflow manual `RiderX Release Candidate` aprovado.
- [ ] AAB Cliente instalado/testado em trilha interna.
- [ ] AAB Motorista instalado/testado em trilha interna.
- [ ] Painel publicado em ambiente de homologação.
- [ ] Login, solicitação, aceite, navegação, finalização, pagamento e histórico testados.
- [ ] Hashes de `release-output/10.42-RC1/SHA256SUMS.txt` arquivados.
