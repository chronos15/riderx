# Aplicação do pacote simplificado 10.46.2

1. Extraia o ZIP na raiz do projeto RiderX, mantendo as pastas `apps`, `supabase` e `scripts`.
2. Confirme a substituição dos arquivos existentes.
3. Publique as Edge Functions corrigidas:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_hotfix_10_46_2.ps1 `
  -ProjectRef cfrhwerykoipspvuxsvh
```

4. Recompile o painel Admin e publique na Vercel.
5. Gere uma nova build do app Cliente.
6. No Admin, abra **Pagamentos e Asaas**, clique em **Validar conexão**, ative **Habilitar Asaas Pix**, escolha **Asaas Pix** e clique em **Publicar pagamentos**.

Não existe migration nova neste hotfix. Caso a Etapa 10.46 ainda não tenha sido aplicada, execute também `executar_banco_10_46.ps1` usando `-Action all`.
