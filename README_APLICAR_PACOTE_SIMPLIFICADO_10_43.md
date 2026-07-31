# Aplicação do pacote simplificado — Etapa 10.43

Este pacote contém somente arquivos novos ou alterados em relação à Etapa 10.42 RC1.1.

## Aplicar

1. Mantenha uma cópia do projeto em que o Gate estrito 10.42 já foi aprovado.
2. Extraia o ZIP simplificado na raiz do projeto.
3. Permita substituir `.gitignore` e `.github/workflows/riderx-release-candidate.yml`.
4. Não remova os `pubspec.lock`, `package-lock.json`, wrappers Gradle ou manifesto de lockfiles já gerados na sua máquina.
5. Execute:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_regression_10_43.ps1 `
  -Mode contracts
```

6. Com Docker e Supabase CLI disponíveis, execute:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_regression_10_43.ps1 `
  -Mode local
```

O modo local recria somente o Supabase local. Não aponte os testes destrutivos para produção.
