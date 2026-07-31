-- Rider X Hotfix 10.46.7
-- Regularização da carteira do motorista por cartão Stripe PaymentSheet e por
-- saldo disponível da conta Stripe Connect, usando reversões idempotentes de
-- transferências anteriores da plataforma para o motorista.

alter table public.platform_operation_settings
  add column if not exists driver_wallet_card_enabled boolean not null default true,
  add column if not exists driver_wallet_stripe_balance_enabled boolean not null default true;

alter table public.driver_wallet_topups
  drop constraint if exists driver_wallet_topups_method_check;
alter table public.driver_wallet_topups
  add constraint driver_wallet_topups_method_check
  check (method in ('pix','boleto','card','stripe_balance'));

alter table public.driver_wallet_topups
  add column if not exists stripe_balance_reference text,
  add column if not exists stripe_balance_reversed_amount numeric(12,2) not null default 0;

create table if not exists public.driver_wallet_stripe_reversals (
  id uuid primary key default gen_random_uuid(),
  topup_id uuid not null references public.driver_wallet_topups(id) on delete cascade,
  driver_id uuid not null references public.drivers(id) on delete cascade,
  driver_transfer_id uuid not null references public.driver_transfers(id) on delete restrict,
  stripe_transfer_id text not null,
  stripe_reversal_id text not null unique,
  amount numeric(12,2) not null check (amount > 0),
  currency text not null default 'BRL' check (currency = 'BRL'),
  raw_response jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  unique(topup_id, driver_transfer_id)
);

create index if not exists idx_driver_wallet_stripe_reversals_topup
  on public.driver_wallet_stripe_reversals(topup_id, created_at);
create index if not exists idx_driver_wallet_stripe_reversals_driver
  on public.driver_wallet_stripe_reversals(driver_id, created_at desc);

alter table public.driver_wallet_stripe_reversals enable row level security;

drop policy if exists driver_wallet_stripe_reversals_owner_select
  on public.driver_wallet_stripe_reversals;
create policy driver_wallet_stripe_reversals_owner_select
on public.driver_wallet_stripe_reversals for select to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = driver_wallet_stripe_reversals.driver_id
      and d.user_id = auth.uid()
  )
);

revoke insert, update, delete on public.driver_wallet_stripe_reversals
  from anon, authenticated;

create or replace function public.record_driver_wallet_stripe_reversal_rpc(
  p_topup_id uuid,
  p_driver_transfer_id uuid,
  p_stripe_reversal_id text,
  p_amount numeric,
  p_raw_response jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_topup public.driver_wallet_topups;
  v_transfer public.driver_transfers;
  v_existing public.driver_wallet_stripe_reversals;
  v_reversal public.driver_wallet_stripe_reversals;
  v_amount numeric(12,2) := round(greatest(coalesce(p_amount, 0), 0), 2);
  v_remaining numeric(12,2);
  v_new_reversed numeric(12,2);
  v_status text;
begin
  if auth.role() <> 'service_role' then
    raise exception 'Apenas o backend financeiro pode registrar reversões Stripe.';
  end if;
  if nullif(trim(coalesce(p_stripe_reversal_id, '')), '') is null then
    raise exception 'Identificador da reversão Stripe ausente.';
  end if;
  if v_amount < 0.01 then raise exception 'Valor de reversão inválido.'; end if;

  select * into v_topup
  from public.driver_wallet_topups
  where id = p_topup_id
  for update;
  if not found then raise exception 'Regularização não encontrada.'; end if;
  if v_topup.method <> 'stripe_balance' then
    raise exception 'A regularização não utiliza saldo Stripe.';
  end if;

  select * into v_existing
  from public.driver_wallet_stripe_reversals
  where stripe_reversal_id = p_stripe_reversal_id
     or (topup_id = p_topup_id and driver_transfer_id = p_driver_transfer_id)
  limit 1;
  if found then
    return jsonb_build_object('duplicate', true, 'reversal', to_jsonb(v_existing));
  end if;

  select * into v_transfer
  from public.driver_transfers
  where id = p_driver_transfer_id
  for update;
  if not found then raise exception 'Repasse Stripe não encontrado.'; end if;
  if v_transfer.driver_id <> v_topup.driver_id then
    raise exception 'O repasse não pertence ao motorista da regularização.';
  end if;
  if v_transfer.provider <> 'stripe' or nullif(trim(coalesce(v_transfer.stripe_transfer_id, '')), '') is null then
    raise exception 'O repasse não é uma transferência Stripe reversível.';
  end if;

  v_remaining := round(greatest(0, v_transfer.amount - coalesce(v_transfer.reversed_amount, 0)), 2);
  if v_amount > v_remaining + 0.01 then
    raise exception 'A reversão Stripe supera o saldo restante do repasse.';
  end if;

  insert into public.driver_wallet_stripe_reversals(
    topup_id, driver_id, driver_transfer_id, stripe_transfer_id,
    stripe_reversal_id, amount, raw_response
  ) values (
    v_topup.id, v_topup.driver_id, v_transfer.id, v_transfer.stripe_transfer_id,
    trim(p_stripe_reversal_id), v_amount, coalesce(p_raw_response, '{}'::jsonb)
  ) returning * into v_reversal;

  v_new_reversed := round(coalesce(v_transfer.reversed_amount, 0) + v_amount, 2);
  v_status := case
    when v_new_reversed >= v_transfer.amount - 0.009 then 'reversed'
    else 'partially_reversed'
  end;

  update public.driver_transfers
  set reversed_amount = least(amount, v_new_reversed),
      status = v_status,
      reversed_at = now(),
      raw_response = coalesce(raw_response, '{}'::jsonb) || jsonb_build_object(
        'wallet_balance_reversal', jsonb_build_object(
          'topup_id', v_topup.id,
          'stripe_reversal_id', p_stripe_reversal_id,
          'amount', v_amount,
          'recorded_at', now()
        )
      ),
      updated_at = now()
  where id = v_transfer.id
  returning * into v_transfer;

  update public.driver_wallet_topups
  set stripe_balance_reversed_amount = (
        select coalesce(sum(r.amount), 0)
        from public.driver_wallet_stripe_reversals r
        where r.topup_id = v_topup.id
      ),
      stripe_balance_reference = coalesce(
        stripe_balance_reference,
        'stripe-balance:' || v_topup.id::text
      ),
      updated_at = now()
  where id = v_topup.id
  returning * into v_topup;

  return jsonb_build_object(
    'duplicate', false,
    'reversal', to_jsonb(v_reversal),
    'transfer', to_jsonb(v_transfer),
    'topup', to_jsonb(v_topup) - 'raw_response'
  );
end;
$$;

revoke all on function public.record_driver_wallet_stripe_reversal_rpc(uuid,uuid,text,numeric,jsonb)
  from public, anon, authenticated;
grant execute on function public.record_driver_wallet_stripe_reversal_rpc(uuid,uuid,text,numeric,jsonb)
  to service_role;

create or replace function public.create_driver_wallet_topup_rpc(
  p_method text,
  p_amount numeric,
  p_idempotency_key text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_wallet public.driver_wallets;
  v_settings public.platform_operation_settings;
  v_method text := lower(trim(coalesce(p_method, '')));
  v_amount numeric(12,2) := round(coalesce(p_amount, 0), 2);
  v_debt numeric(12,2);
  v_provider_min numeric(12,2);
  v_max_amount numeric(12,2);
  v_topup public.driver_wallet_topups;
begin
  select * into v_driver from public.drivers where user_id = auth.uid() limit 1;
  if not found then raise exception 'Motorista não encontrado.'; end if;

  select * into v_settings from public.platform_operation_settings where id = 1;
  if coalesce(v_settings.driver_wallet_enabled, false) is false then
    raise exception 'A carteira da plataforma está desativada.';
  end if;
  if v_method not in ('pix','boleto','card','stripe_balance') then
    raise exception 'Forma de regularização inválida.';
  end if;
  if v_method = 'pix' and not v_settings.driver_wallet_pix_enabled then
    raise exception 'A regularização por Pix está desativada.';
  end if;
  if v_method = 'boleto' and not v_settings.driver_wallet_boleto_enabled then
    raise exception 'A regularização por boleto está desativada.';
  end if;
  if v_method = 'card' and not v_settings.driver_wallet_card_enabled then
    raise exception 'A regularização por cartão está desativada.';
  end if;
  if v_method = 'stripe_balance' and not v_settings.driver_wallet_stripe_balance_enabled then
    raise exception 'A regularização com saldo Stripe está desativada.';
  end if;

  v_provider_min := case
    when v_method = 'boleto' then 5.00
    when v_method = 'stripe_balance' then 0.01
    else 0.50
  end;
  if v_amount < v_provider_min then
    raise exception 'O valor mínimo para esta regularização é R$ %.',
      to_char(v_provider_min, 'FM999999990D00');
  end if;

  perform public.ensure_driver_wallet_internal(v_driver.id);
  select * into v_wallet from public.driver_wallets where driver_id = v_driver.id for update;
  v_debt := greatest(0, -v_wallet.balance);
  if v_debt <= 0 then raise exception 'Não existe saldo devedor para regularizar.'; end if;
  if v_amount < least(v_settings.driver_wallet_topup_min_amount, v_debt)
     and v_method <> 'stripe_balance' then
    raise exception 'O valor mínimo para regularização é R$ %.',
      to_char(least(v_settings.driver_wallet_topup_min_amount, v_debt), 'FM999999990D00');
  end if;

  v_max_amount := case
    when v_method = 'stripe_balance' then v_debt
    else greatest(v_debt, v_provider_min)
  end;
  if v_amount > v_max_amount + 0.01 then
    raise exception 'O pagamento não pode superar R$ %.',
      to_char(v_max_amount, 'FM999999990D00');
  end if;

  select * into v_topup
  from public.driver_wallet_topups
  where idempotency_key = p_idempotency_key;
  if found then
    if v_topup.driver_id <> v_driver.id or v_topup.user_id <> auth.uid() then
      raise exception 'A chave de idempotência já pertence a outra regularização.';
    end if;
    return jsonb_build_object('topup', to_jsonb(v_topup) - 'raw_response', 'duplicate', true);
  end if;

  insert into public.driver_wallet_topups(
    driver_id, user_id, method, provider, amount, idempotency_key
  ) values (
    v_driver.id, auth.uid(), v_method, 'stripe', v_amount, p_idempotency_key
  ) returning * into v_topup;

  return jsonb_build_object('topup', to_jsonb(v_topup), 'duplicate', false);
end;
$$;

revoke all on function public.create_driver_wallet_topup_rpc(text,numeric,text) from public;
grant execute on function public.create_driver_wallet_topup_rpc(text,numeric,text) to authenticated;

create or replace function public.settle_driver_wallet_topup_rpc(
  p_topup_id uuid,
  p_provider_payment_id text,
  p_paid_amount numeric
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_topup public.driver_wallet_topups;
  v_existing_entry public.driver_wallet_entries;
  v_result jsonb;
  v_paid numeric(12,2) := round(coalesce(p_paid_amount, 0), 2);
  v_description text;
begin
  select * into v_topup
  from public.driver_wallet_topups
  where id = p_topup_id
  for update;
  if not found then raise exception 'Regularização não encontrada.'; end if;

  select * into v_existing_entry
  from public.driver_wallet_entries
  where source_key = 'driver-wallet-topup:' || v_topup.id::text;
  if found then
    return jsonb_build_object(
      'topup', to_jsonb(v_topup) - 'raw_response',
      'entry', to_jsonb(v_existing_entry),
      'duplicate', true
    );
  end if;

  if v_paid + 0.01 < v_topup.amount then
    raise exception 'O valor pago é inferior ao valor da regularização.';
  end if;

  v_description := case v_topup.method
    when 'pix' then 'Regularização da carteira por Pix'
    when 'boleto' then 'Regularização da carteira por boleto'
    when 'card' then 'Regularização da carteira por cartão'
    when 'stripe_balance' then 'Regularização com saldo da conta Stripe'
    else 'Regularização da carteira'
  end;

  update public.driver_wallet_topups
  set status = 'paid',
      stripe_payment_intent_id = case
        when method in ('pix','boleto','card') and provider = 'stripe'
          then coalesce(stripe_payment_intent_id, nullif(p_provider_payment_id, ''))
        else stripe_payment_intent_id
      end,
      stripe_balance_reference = case
        when method = 'stripe_balance'
          then coalesce(stripe_balance_reference, nullif(p_provider_payment_id, ''))
        else stripe_balance_reference
      end,
      paid_at = coalesce(paid_at, now()),
      status_detail = case
        when method = 'stripe_balance' then 'Saldo Stripe conciliado com reversões de repasses'
        when provider = 'asaas' then 'Pagamento conciliado pelo Asaas'
        else 'Pagamento conciliado pela Stripe'
      end,
      updated_at = now()
  where id = v_topup.id
  returning * into v_topup;

  v_result := public.post_driver_wallet_entry_internal(
    v_topup.driver_id,
    v_topup.amount,
    'topup_payment',
    'driver-wallet-topup:' || v_topup.id::text,
    v_description,
    null,
    null,
    jsonb_build_object(
      'topup_id', v_topup.id,
      'method', v_topup.method,
      'provider', v_topup.provider,
      'provider_payment_id', p_provider_payment_id
    ),
    null
  );

  return jsonb_build_object(
    'topup', to_jsonb(v_topup) - 'raw_response',
    'wallet_result', v_result,
    'duplicate', false
  );
end;
$$;

revoke all on function public.settle_driver_wallet_topup_rpc(uuid,text,numeric)
  from public, anon, authenticated;
grant execute on function public.settle_driver_wallet_topup_rpc(uuid,text,numeric)
  to service_role;

create or replace function public.get_my_driver_wallet_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_wallet public.driver_wallets;
  v_settings public.platform_operation_settings;
  v_payment_settings public.driver_payment_settings;
  v_entries jsonb;
  v_topups jsonb;
  v_connect public.driver_connect_accounts;
  v_asaas_ready boolean;
begin
  select * into v_driver from public.drivers where user_id=auth.uid() limit 1;
  if not found then raise exception 'Motorista não encontrado.'; end if;
  perform public.ensure_driver_wallet_internal(v_driver.id);
  v_wallet := public.refresh_driver_wallet_state_internal(v_driver.id);
  select * into v_settings from public.platform_operation_settings where id=1;
  select * into v_payment_settings from public.driver_payment_settings where driver_id=v_driver.id;
  select * into v_connect from public.driver_connect_accounts where driver_id=v_driver.id and provider='stripe' limit 1;
  v_asaas_ready := coalesce(v_settings.asaas_pix_enabled,false)
    and coalesce(v_settings.asaas_payout_enabled,false)
    and coalesce(v_payment_settings.payout_pix_enabled,false)
    and nullif(trim(coalesce(v_payment_settings.payout_pix_key,'')),'') is not null;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',e.id,'ride_id',e.ride_id,'entry_type',e.entry_type,'amount',e.amount,
    'balance_after',e.balance_after,'description',e.description,'metadata',e.metadata,'created_at',e.created_at
  ) order by e.created_at desc),'[]'::jsonb) into v_entries
  from (select * from public.driver_wallet_entries where driver_id=v_driver.id order by created_at desc limit 50) e;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',t.id,'method',t.method,'provider',t.provider,'amount',t.amount,'status',t.status,
    'checkout_url',t.checkout_url,'pix_qr_code',t.pix_qr_code,'pix_qr_code_image',t.pix_qr_code_image,
    'boleto_number',t.boleto_number,'boleto_pdf_url',t.boleto_pdf_url,'boleto_hosted_url',t.boleto_hosted_url,
    'provider_receipt_url',t.provider_receipt_url,'stripe_balance_reversed_amount',t.stripe_balance_reversed_amount,
    'expires_at',t.expires_at,'paid_at',t.paid_at,'created_at',t.created_at
  ) order by t.created_at desc),'[]'::jsonb) into v_topups
  from (select * from public.driver_wallet_topups where driver_id=v_driver.id order by created_at desc limit 20) t;

  return jsonb_build_object(
    'enabled',coalesce(v_settings.driver_wallet_enabled,false),
    'wallet',to_jsonb(v_wallet),'balance',v_wallet.balance,
    'debt_balance',greatest(0,-v_wallet.balance),'credit_balance',greatest(0,v_wallet.balance),
    'status',v_wallet.status,'recovery_mode_enabled',v_wallet.recovery_mode_enabled,
    'can_go_online',v_wallet.status<>'blocked',
    'digital_recovery_available',v_asaas_ready or (
      coalesce(v_connect.transfers_enabled,false) and coalesce(v_connect.onboarding_status,'')='enabled'
    ),
    'limits',jsonb_build_object('warning',v_settings.driver_wallet_warning_limit,'blocked',v_settings.driver_wallet_negative_limit,'topup_min',v_settings.driver_wallet_topup_min_amount),
    'methods',jsonb_build_object(
      'pix',v_settings.driver_wallet_pix_enabled,
      'boleto',v_settings.driver_wallet_boleto_enabled,
      'card',v_settings.driver_wallet_card_enabled,
      'stripe_balance',v_settings.driver_wallet_stripe_balance_enabled
    ),
    'providers',jsonb_build_object(
      'pix',v_settings.driver_wallet_pix_provider,
      'asaas_payout_ready',v_asaas_ready,
      'stripe_connect_ready',coalesce(v_connect.transfers_enabled,false) and coalesce(v_connect.onboarding_status,'')='enabled'
    ),
    'entries',v_entries,'topups',v_topups
  );
end;
$$;

revoke all on function public.get_my_driver_wallet_rpc() from public;
grant execute on function public.get_my_driver_wallet_rpc() to authenticated;
