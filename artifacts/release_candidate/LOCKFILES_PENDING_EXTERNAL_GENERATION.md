# Lockfiles pendentes de geração externa

A entrega não contém lockfiles artificiais. O mesmo comando atualiza os dois `gradle-wrapper.jar` legados para o Wrapper oficial 8.13. Este ambiente não possui Flutter/Dart e o registry npm acessível retornou `404` para as dependências do painel.

Execute em uma máquina com Flutter 3.38.6, Node 22.16.0 e acesso aos registries oficiais:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\generate_lockfiles_10_42.ps1
```

Depois, confirme:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\verify_release_candidate_10_42.ps1 -StrictLockfiles
```
