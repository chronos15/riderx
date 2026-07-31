# Aplicação do pacote simplificado 10.44

Extraia o conteúdo sobre a raiz do RiderX que já passou pela Etapa 10.42 RC1.1 e pela Etapa 10.43.

```text
C:\Users\Dev_\Documents\fluuter_ui_2
```

Permita substituir os arquivos. O pacote não contém `.env`, keystores, `key.properties`, `pubspec.lock` ou `package-lock.json`, portanto preserva as configurações e lockfiles gerados na sua máquina.

Depois execute:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_navigation_stability_10_44.ps1
```

Antes de publicar, teste um reroute real/simulado e um gesto manual de câmera.
