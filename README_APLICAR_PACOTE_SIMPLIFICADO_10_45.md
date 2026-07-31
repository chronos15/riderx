# Aplicar pacote simplificado — Etapa 10.45

1. Faça backup da pasta atual e do Supabase.
2. Extraia o ZIP simplificado na raiz do projeto.
3. Permita substituir os arquivos existentes.
4. Não apague `.env`, lockfiles, wrappers ou assinatura Android existentes.
5. Regere o `package-lock.json` do Admin porque a versão passou para 1.0.5:

```powershell
cd .\apps\admin_panel
npm install --package-lock-only --ignore-scripts
cd ..\..
```

6. Valide:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_financial_reconciliation_10_45.ps1 `
  -Mode quality
```

7. Publique na ordem segura com:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\deploy_stage_10_45.ps1 `
  -Action all
```

8. Execute o snippet pós-deploy.
9. Comece com `driver_wallet_enabled=false`, faça testes e ative pelo Admin. Enquanto estiver desativada, a carteira não aparece no app e não altera matching, taxas ou repasses.
