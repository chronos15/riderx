#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-validate}"
PROJECT_REF="${PROJECT_REF:-cfrhwerykoipspvuxsvh}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

case "$ACTION" in
  validate|db-push|functions|all) ;;
  *) echo "Uso: $0 [validate|db-push|functions|all]" >&2; exit 2 ;;
esac

run() { printf '\n==> %s\n' "$1"; shift; "$@"; }

if command -v supabase >/dev/null 2>&1; then
  SUPABASE=(supabase)
elif command -v npx >/dev/null 2>&1; then
  SUPABASE=(npx --yes supabase)
else
  echo 'Supabase CLI ou npx não encontrado.' >&2
  exit 1
fi

run 'Validando a Etapa 10.45 e a preservação funcional' \
  python3 scripts/verify_stage_10_45.py --enforce-preserved

[[ "$ACTION" == validate ]] && { echo 'Validação concluída; nada foi publicado.'; exit 0; }
[[ -n "$PROJECT_REF" ]] || { echo 'Defina PROJECT_REF.' >&2; exit 1; }

if [[ "$ACTION" == db-push || "$ACTION" == all ]]; then
  run "Vinculando projeto Supabase $PROJECT_REF" "${SUPABASE[@]}" link --project-ref "$PROJECT_REF"
  run 'Aplicando migrations pendentes, incluindo a 040' "${SUPABASE[@]}" db push
fi

if [[ "$ACTION" == functions || "$ACTION" == all ]]; then
  run 'Publicando driver_wallet com JWT obrigatório' \
    "${SUPABASE[@]}" functions deploy driver_wallet --project-ref "$PROJECT_REF"
  run 'Publicando driver_wallet_return como retorno público' \
    "${SUPABASE[@]}" functions deploy driver_wallet_return --no-verify-jwt --project-ref "$PROJECT_REF"
  run 'Publicando stripe_payment_webhook' \
    "${SUPABASE[@]}" functions deploy stripe_payment_webhook --no-verify-jwt --project-ref "$PROJECT_REF"
fi

printf '\nPublicação concluída. Execute o snippet 040 e mantenha driver_wallet_enabled=false até os testes controlados.\n'
