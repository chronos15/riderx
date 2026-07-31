# Aplicar pacote simplificado — Rider X 10.46.6

1. Faça backup do projeto atual.
2. Extraia o ZIP simplificado na raiz do Rider X.
3. Confirme a substituição dos arquivos existentes.
4. Execute:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\executar_hotfix_10_46_6.ps1 `
  -Action all `
  -ProjectRef cfrhwerykoipspvuxsvh `
  -AsaasEnvironment sandbox
```

O pacote simplificado deve ser aplicado sobre o Hotfix 10.46.5 ou sobre o projeto
completo mais recente que já contenha as migrations 041 a 044.

Depois, publique o Admin, gere novas builds dos aplicativos e execute a
homologação descrita em `README_HOTFIX_10_46_6_ESTABILIZACAO_FINANCEIRA.md`.
