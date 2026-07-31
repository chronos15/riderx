# Aplicar o pacote simplificado — Rider X 10.46.3

1. Feche o Flutter, o painel Admin e terminais que estejam usando o projeto.
2. Faça um backup da pasta atual.
3. Extraia este ZIP diretamente na raiz do Rider X e confirme a substituição dos arquivos.
4. Execute:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_hotfix_10_46_3.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh `
  -AsaasEnvironment sandbox
```

5. Informe a API Key Sandbox e o mesmo token configurado no webhook do Asaas.
6. No Asaas, reative a fila do webhook que aparece como **Interrompida**.
7. Publique novamente o Admin e gere uma nova build do app Cliente.
8. No Admin, abra **Pagamentos e Asaas** e clique em **Validar conexão**.

O script só conclui a ação `all` quando a API do Asaas e o webhook responderem corretamente com o backend 10.46.3.
