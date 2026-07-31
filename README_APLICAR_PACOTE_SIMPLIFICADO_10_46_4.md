# Aplicar pacote simplificado 10.46.4

Extraia o ZIP simplificado diretamente na raiz do seu projeto Rider X e confirme a substituição dos arquivos existentes.

Depois execute:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_hotfix_10_46_4.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh `
  -AsaasEnvironment sandbox
```

Em seguida, gere uma nova build do app Motorista.
