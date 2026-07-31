# RiderX — Hotfix 10.28

Correções no mapa e na navegação do app Motorista:

- elimina reenquadramento da câmera a cada amostra de GPS fora da navegação;
- evita recriação do bitmap do veículo em cada atualização;
- substitui o ponto azul pelo marcador do veículo também antes da corrida;
- faz o veículo acompanhar o magnetómetro fora da navegação;
- durante a navegação usa heading de deslocamento, evitando giros por vibração do aparelho;
- reduz a animação para terminar antes da próxima amostra GPS, removendo atraso acumulado;
- prioriza heading real do movimento na câmera;
- aumenta a confirmação de desvio e adiciona cooldown de recálculo;
- evita correção de rota por ruído normal do GPS.

## Executar

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\run_hotfix_10_28_navigation.ps1 -Action run
```

## Analisar

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\run_hotfix_10_28_navigation.ps1 -Action analyze
```

## APK

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\run_hotfix_10_28_navigation.ps1 -Action apk
```

O script usa diretamente o comando `flutter`; não utiliza FVM.
Não há alteração de banco, Supabase ou Edge Functions.
