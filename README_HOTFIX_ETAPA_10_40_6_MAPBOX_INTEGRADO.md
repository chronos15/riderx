# RiderX Hotfix 10.40.6 — Mapbox integrado na tela principal

## Objetivo

Eliminar a duplicidade de mapas durante a corrida. A navegação não abre mais a
`RiderXNavigationActivity` por cima do Flutter.

O mapa principal da `DriverOperationPage` passa a ser a única superfície de
navegação. Ele usa o `MapWidget` do Mapbox, que é renderizado pelo SDK nativo do
Android dentro da tela Flutter, preservando a UI já aprovada.

## Resultado esperado

- Uma única tela durante toda a corrida.
- O botão Voltar não revela um segundo mapa antigo.
- UI antiga preservada:
  - banner da próxima conversão;
  - NAV/TOP;
  - 2D/3D;
  - voz;
  - visão geral;
  - recentralização manual;
  - rotas alternativas;
  - bottom sheet da corrida.
- Zoom NAV mantido em `19.45` no retrato e `19.65` no paisagem.
- Zoom TOP mantido em `17.20`.
- Seta integrada reduzida para `0.18` no NAV e `0.14` no TOP.
- Polyline principal reduzida para `6.2 dp` no NAV e `5.0 dp` no TOP.
- A Activity nativa de rota foi removida do Manifest para impedir abertura
  acidental. O Free Drive nativo permanece disponível.

## Correção do PowerShell

O script anterior falhava quando Gradle, Windows Defender ou o próprio sistema
apagava um arquivo enquanto `Remove-Item` percorria a árvore.

A limpeza agora:

1. encerra o daemon do Gradle;
2. tenta remover cada pasta até quatro vezes;
3. considera sucesso quando o caminho já desapareceu;
4. usa `rd /s /q` como fallback;
5. não encerra o hotfix por um `DirectoryNotFoundException` durante a limpeza.

## Executar

Na raiz do projeto:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_6_integrated_navigation.ps1 `
  -Action run
```

APK debug:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_6_integrated_navigation.ps1 `
  -Action apk-debug
```

Não é necessário `supabase db push` nem deploy de Edge Functions.
