# RiderX Hotfix 10.40.12 — tema do mapa, rota gradiente, marcadores e LifecycleOwner

## Correções principais

- Corrige a falha `Please ensure that the hosting activity/fragment is a valid LifecycleOwner`.
- `MainActivity` agora herda de `FlutterFragmentActivity`.
- A PlatformView registra explicitamente o `LifecycleOwner` no `MapView`.
- Mantém a correção do `buildings3DController` sem `lateinit`.
- Remove a duplicidade do método `dispose()` no widget Flutter nativo.

## Visual da rota

- Tema claro: mapa Navigation Day e polyline violeta com gradiente `#603AF3 → #A32CE6`.
- Tema escuro: mapa Navigation Night e polyline laranja com gradiente `#F27016 → #FFB020`.
- A linha mantém um contorno discreto para contraste sem esconder a rua.
- A rota principal continua fina e as alternativas continuam selecionáveis.

## Origem e destino

Nos apps Motorista e Cliente:

- origem: bolinha com contorno branco;
- destino: pin de localização com centro branco;
- cores acompanham o tema da rota.

## Versões

- Motorista: `1.0.28+44`
- Cliente: `1.0.24+39`

## Execução

Motorista:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_12_map_theme_route.ps1 `
  -App driver `
  -Action run
```

Cliente:

```powershell
powershell -ExecutionPolicy Bypass `
  -File .\scripts\run_hotfix_10_40_12_map_theme_route.ps1 `
  -App client `
  -Action run
```

Não exige `supabase db push` nem deploy de Edge Functions.
