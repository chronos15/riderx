# Rider X — Hotfix 10.38

## Navegação Mapbox profissional

Este hotfix redesenha o modo de corrida do aplicativo do motorista e mantém o aplicativo do cliente mais simples.

### App Motorista

- Banner azul com próxima manobra, distância e nome da via.
- Prévia da manobra seguinte.
- Painel de limite de velocidade e velocidade atual.
- Painel inferior com horário estimado de chegada, minutos e quilômetros restantes.
- Marcador principal trocado pelo ícone de seta de navegação.
- Alternância independente entre:
  - **Navegação:** câmera acompanha a seta e gira conforme o trajeto.
  - **Top View:** câmera enquadra a rota com norte para cima.
  - **2D:** mapa sem inclinação.
  - **3D:** câmera inclinada e edifícios extrudados quando o estilo Mapbox disponibiliza a fonte `building`.
- Controles para centralizar, ativar/desativar voz e abrir o menu.
- Rotas alternativas em cinza. Ao tocar em uma delas, ela passa a ser a rota principal azul.
- Map matching e recálculo continuam sendo alimentados pela localização em tempo real.

### App Cliente

- Mapa em top view, com norte para cima.
- Polyline da rota ativa.
- Acompanhamento da posição do motorista em tempo real.
- Marcador do motorista exibido como seta, sem o antigo carrinho.

## Backend

A função `route_directions` agora solicita alternativas e devolve:

- `route_options`
- `navigation_steps`
- `segment_speed_limits_kph`
- distância e duração por alternativa

Publique a função depois de aplicar o hotfix:

```powershell
npx supabase functions deploy route_directions
```

O token Mapbox usado pela Edge Function deve permanecer como secret no Supabase:

```powershell
npx supabase secrets set MAPBOX_ACCESS_TOKEN="SEU_TOKEN_MAPBOX"
```

## Aplicação

Projeto completo:

```powershell
cd apps\driver_app
flutter clean
flutter pub get
flutter run
```

```powershell
cd apps\client_app
flutter clean
flutter pub get
flutter run
```

## Observações

- O estilo claro padrão é `mapbox://styles/mapbox/streets-v12`.
- O estilo escuro padrão é `mapbox://styles/mapbox/dark-v11`.
- Estilos personalizados também podem ser usados através de `MAPBOX_STYLE_LIGHT` e `MAPBOX_STYLE_DARK`.
- As rotas alternativas dependem de o Mapbox Directions devolver mais de uma opção para o trajeto consultado.
