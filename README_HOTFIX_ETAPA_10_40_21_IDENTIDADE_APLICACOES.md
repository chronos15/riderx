# RiderX Hotfix 10.40.21 — Ícones Android/iOS e favicon Admin

Este hotfix integra a identidade visual aprovada nas três aplicações sem alterar fluxos, regras de corrida, mapas, navegação ou backend.

## Aplicações

### RiderX Motorista
- Ícone Android substituído em `mdpi`, `hdpi`, `xhdpi`, `xxhdpi` e `xxxhdpi`.
- Incluído `ic_launcher_round.png` e referência `android:roundIcon`.
- AppIcon iOS regenerado em todos os tamanhos exigidos pelo catálogo atual.
- Fonte 1024x1024 armazenada em `docs/branding/riderx-driver-app-icon.png`.

### RiderX Cliente
- Ícone Android substituído em todas as densidades.
- Incluído ícone circular Android.
- AppIcon iOS regenerado em todos os tamanhos.
- Fonte 1024x1024 armazenada em `docs/branding/riderx-client-app-icon.png`.

### RiderX Admin
- Adicionados `favicon.ico`, favicons PNG 16/32, Apple Touch Icon e ícones 192/512.
- Adicionado `site.webmanifest`.
- Atualizado `index.html` com favicon, manifest e theme-color.
- Fonte 1024x1024 armazenada em `docs/branding/riderx-admin-app-icon.png`.

## Versões
- Cliente: `1.0.30+45`
- Motorista: `1.0.34+50`
- Admin: `1.0.2`

## Backend
Não requer migração do Supabase, secrets ou deploy de Edge Functions.
