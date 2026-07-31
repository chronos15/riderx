from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
errors: list[str] = []
checks = 0

def require(path: str, *needles: str) -> None:
    global checks
    file = ROOT / path
    if not file.exists():
        errors.append(f'Arquivo ausente: {path}')
        return
    text = file.read_text(encoding='utf-8')
    for needle in needles:
        checks += 1
        if needle not in text:
            errors.append(f'{path}: conteúdo obrigatório ausente: {needle}')

require(
    'supabase/functions/pix_payment_gateway/index.ts',
    'safeAsaasPayment,',
    "const VERSION = '10.46.7'",
    'raw_response: safeAsaasPayment(recovered)',
)
require(
    'supabase/functions/driver_wallet/index.ts',
    "const VERSION = '10.46.7'",
    'async function createCardTopup(',
    'async function recoverWithStripeBalance(',
    'record_driver_wallet_stripe_reversal_rpc',
    "'payment_method_types[0]': 'card'",
    "headers: { 'Stripe-Account': String(connect.stripe_account_id) }",
    'payment_sheet: paymentSheetPayload(intent)',
)
require(
    'supabase/migrations/046_hotfix_10_46_7_driver_wallet_card_stripe_balance.sql',
    "check (method in ('pix','boleto','card','stripe_balance'))",
    'driver_wallet_card_enabled',
    'driver_wallet_stripe_balance_enabled',
    'create table if not exists public.driver_wallet_stripe_reversals',
    'record_driver_wallet_stripe_reversal_rpc',
    "when 'card' then 'Regularização da carteira por cartão'",
    "when 'stripe_balance' then 'Regularização com saldo da conta Stripe'",
)
require(
    'apps/driver_app/lib/views/home/driver_wallet_page.dart',
    "title: 'Pagar com cartão'",
    "title: 'Usar saldo da conta Stripe'",
    'StripePaymentService.instance.presentPaymentSheet',
    "_createTopup('stripe_balance')",
)
require(
    'apps/driver_app/lib/services/stripe_payment_service.dart',
    "Stripe.urlScheme = 'riderxdriver'",
    "returnURL: 'riderxdriver://stripe-redirect'",
)
require('apps/driver_app/pubspec.yaml', 'flutter_stripe: 13.1.0', 'version: 1.0.47+62')
require(
    'apps/admin_panel/src/views/settings/OperationsSettings.tsx',
    'driver_wallet_card_enabled: true',
    'driver_wallet_stripe_balance_enabled: true',
    'Pagamento por cartão',
    'Usar saldo Stripe',
)
require(
    'supabase/config.toml',
    'riderxdriver://stripe-redirect',
    '[functions.stripe_payment_webhook]',
    'verify_jwt = false',
)

try:
    ET.parse(ROOT / 'apps/driver_app/android/app/src/main/AndroidManifest.xml')
    checks += 1
except Exception as exc:
    errors.append(f'AndroidManifest.xml inválido: {exc}')

manifest = (ROOT / 'apps/driver_app/android/app/src/main/AndroidManifest.xml').read_text(encoding='utf-8')
checks += 1
if 'android:host="stripe-redirect"' not in manifest:
    errors.append('AndroidManifest.xml sem deep link stripe-redirect.')

for path in [
    ROOT / 'apps/driver_app/lib/views/home/driver_wallet_page.dart',
    ROOT / 'apps/driver_app/lib/services/stripe_payment_service.dart',
]:
    text = path.read_text(encoding='utf-8')
    cleaned = re.sub(r"//.*?$|/\*.*?\*/|'(?:\\.|[^'\\])*'|\"(?:\\.|[^\"\\])*\"", '', text, flags=re.M | re.S)
    pairs = {'(': ')', '[': ']', '{': '}'}
    stack: list[str] = []
    for char in cleaned:
        if char in pairs:
            stack.append(char)
        elif char in pairs.values():
            if not stack or pairs[stack.pop()] != char:
                errors.append(f'{path.relative_to(ROOT)}: delimitadores desbalanceados.')
                break
    else:
        if stack:
            errors.append(f'{path.relative_to(ROOT)}: delimitadores não fechados.')
        else:
            checks += 1

sql = (ROOT / 'supabase/migrations/046_hotfix_10_46_7_driver_wallet_card_stripe_balance.sql').read_text(encoding='utf-8')
checks += 1
if sql.count('$$') % 2 != 0:
    errors.append('Migration 046 com blocos PL/pgSQL desbalanceados.')

if errors:
    print('[FAIL] Hotfix 10.46.7')
    for error in errors:
        print(' -', error)
    sys.exit(1)
print(f'[OK] Hotfix 10.46.7: {checks} verificações estruturais aprovadas.')
