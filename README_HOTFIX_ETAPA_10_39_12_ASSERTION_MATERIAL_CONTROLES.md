# RiderX — Hotfix 10.39.12

## Erro corrigido

A tela vermelha era causada por esta regra do Flutter Material:

- `shape` e `borderRadius` não podem ser informados ao mesmo tempo no mesmo widget `Material`.

No Hotfix 10.39.11, `_NavigationActionButton` recebeu os dois parâmetros. Como esse componente é usado por NAV/TOP, 2D/3D, recentralização, som e menu, a mesma assertion era emitida várias vezes e os controles deixavam de renderizar.

## Correção aplicada

O `borderRadius` direto do `Material` foi removido. O arredondamento e a borda continuam definidos unicamente em:

```dart
shape: RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(18),
  side: BorderSide(color: AppTheme.borderColor(context)),
),
```

O `InkWell` mantém seu próprio `borderRadius` apenas para recortar corretamente o efeito de toque, o que é válido.

## Resultado esperado

- tela de navegação sem tela vermelha;
- controles NAV/TOP visíveis;
- controles 2D/3D visíveis;
- som e menu visíveis;
- recentralização aparece após movimentar o mapa;
- cards continuam claros no tema claro;
- linhas verdes continuam ocultas;
- somente a polyline do RiderX permanece como rota colorida.

## Validar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\verify_hotfix_10_39_12.ps1
```

## Executar

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_39_12_navigation.ps1 `
  -Action run
```

## Gerar APK

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_39_12_navigation.ps1 `
  -Action apk
```
