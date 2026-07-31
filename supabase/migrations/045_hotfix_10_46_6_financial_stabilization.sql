-- Rider X - Hotfix 10.46.6
-- Estabilização financeira: fila durável de webhooks, conciliação observável,
-- proteção contra regressão de status e diagnóstico administrativo.

-- ---------------------------------------------------------------------------
-- Eventos de webhook passam a possuir estado de processamento e retentativa.
-- ---------------------------------------------------------------------------
alter table public.payment_webhook_events
  add column if not exists processing_status text not null default 'queued',
  add column if not exists processing_attempts integer not null default 0,
  add column if not exists processing_started_at timestamptz,
  add column if not exists last_attempt_at timestamptz,
  add column if not exists next_retry_at timestamptz,
  add column if not exists updated_at timestamptz not null default now();

alter table public.payment_webhook_events
  drop constraint if exists payment_webhook_events_processing_status_check;
alter table public.payment_webhook_events
  add constraint payment_webhook_events_processing_status_check
  check (processing_status in (
    'queued','processing','retry','unmatched','processed','ignored','dead_letter'
  ));

update public.payment_webhook_events
set processing_status = case
      when processed_at is not null and coalesce(processing_error, '') ilike 'Evento ignorado%' then 'ignored'
      when processed_at is not null then 'processed'
      when processing_error is not null then 'retry'
      else 'queued'
    end,
    next_retry_at = case
      when processed_at is null and processing_error is not null then now()
      else next_retry_at
    end,
    updated_at = now()
where processing_status = 'queued'
  and (processed_at is not null or processing_error is not null);

create index if not exists idx_payment_webhook_events_reconciliation_queue
  on public.payment_webhook_events(provider, processing_status, next_retry_at, created_at)
  where processing_status in ('queued','retry','unmatched','processing');

create index if not exists idx_payment_webhook_events_object
  on public.payment_webhook_events(provider, provider_payment_id, created_at desc)
  where provider_payment_id is not null;

-- ---------------------------------------------------------------------------
-- Metadados de conciliação para pagamentos, carteira e repasses.
-- ---------------------------------------------------------------------------
alter table public.payment_transactions
  add column if not exists provider_status text,
  add column if not exists last_provider_sync_at timestamptz,
  add column if not exists reconciliation_attempts integer not null default 0,
  add column if not exists reconciliation_error text;

alter table public.driver_wallet_topups
  add column if not exists provider_status text,
  add column if not exists refunded_amount numeric(12,2) not null default 0,
  add column if not exists refunded_at timestamptz,
  add column if not exists last_provider_sync_at timestamptz,
  add column if not exists reconciliation_attempts integer not null default 0,
  add column if not exists reconciliation_error text;

alter table public.driver_transfers
  add column if not exists provider_status text,
  add column if not exists last_provider_sync_at timestamptz,
  add column if not exists reconciliation_attempts integer not null default 0,
  add column if not exists reconciliation_error text;

create index if not exists idx_payment_transactions_asaas_reconciliation
  on public.payment_transactions(status, last_provider_sync_at, updated_at)
  where provider = 'asaas';

create index if not exists idx_driver_wallet_topups_asaas_reconciliation
  on public.driver_wallet_topups(status, last_provider_sync_at, updated_at)
  where provider = 'asaas';

create index if not exists idx_driver_transfers_asaas_reconciliation
  on public.driver_transfers(status, last_provider_sync_at, updated_at)
  where provider = 'asaas';

-- O fluxo Asaas já produz estes estados em estornos da carteira.
alter table public.driver_wallet_topups
  drop constraint if exists driver_wallet_topups_status_check;
alter table public.driver_wallet_topups
  add constraint driver_wallet_topups_status_check
  check (status in (
    'pending','processing','paid','failed','expired','cancelled',
    'refund_pending','partially_refunded','refunded'
  ));

-- ---------------------------------------------------------------------------
-- Estornos financeiros idempotentes da carteira e dos repasses.
-- ---------------------------------------------------------------------------
alter table public.driver_wallets
  add column if not exists total_topup_refunds numeric(12,2) not null default 0;

alter table public.driver_wallet_entries
  drop constraint if exists driver_wallet_entries_entry_type_check;
alter table public.driver_wallet_entries
  add constraint driver_wallet_entries_entry_type_check check (entry_type in (
    'physical_platform_fee',
    'digital_debt_recovery',
    'digital_recovery_reversal',
    'topup_payment',
    'topup_refund',
    'admin_adjustment'
  ));

alter table public.driver_transfers
  add column if not exists pre_transfer_refund_amount numeric(12,2) not null default 0;

alter table public.driver_transfers
  drop constraint if exists driver_transfers_wallet_amounts_check;
alter table public.driver_transfers
  add constraint driver_transfers_wallet_amounts_check check (
    gross_amount >= 0
    and debt_recovered_amount >= 0
    and debt_recovery_reversed_amount >= 0
    and pending_refund_reconciliation_amount >= 0
    and pre_transfer_refund_amount >= 0
    and debt_recovered_amount <= gross_amount + 0.01
    and debt_recovery_reversed_amount <= debt_recovered_amount + 0.01
  );

create table if not exists public.driver_transfer_refund_actions (
  id uuid primary key default gen_random_uuid(),
  driver_transfer_id uuid not null references public.driver_transfers(id) on delete cascade,
  source_key text not null unique,
  action_type text not null check (action_type in ('pending_transfer','withheld_before_transfer')),
  amount numeric(12,2) not null check (amount > 0),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists idx_driver_transfer_refund_actions_transfer
  on public.driver_transfer_refund_actions(driver_transfer_id, created_at desc);

alter table public.driver_transfer_refund_actions enable row level security;
drop policy if exists driver_transfer_refund_actions_admin_select
  on public.driver_transfer_refund_actions;
create policy driver_transfer_refund_actions_admin_select
  on public.driver_transfer_refund_actions for select to authenticated
  using (public.is_admin());
revoke insert, update, delete on public.driver_transfer_refund_actions
  from public, anon, authenticated;

create or replace function public.reverse_driver_wallet_topup_rpc(
  p_topup_id uuid,
  p_amount numeric,
  p_source_key text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_topup public.driver_wallet_topups;
  v_original public.driver_wallet_entries;
  v_existing public.driver_wallet_entries;
  v_wallet public.driver_wallets;
  v_result jsonb;
  v_amount numeric(12,2) := round(greatest(coalesce(p_amount, 0), 0), 2);
  v_already_refunded numeric(12,2);
  v_duplicate boolean := false;
begin
  if auth.role() <> 'service_role' then
    raise exception 'Apenas o backend financeiro.';
  end if;
  if v_amount < 0.01 then
    return jsonb_build_object('required', false, 'duplicate', true, 'amount', 0);
  end if;
  if nullif(trim(coalesce(p_source_key, '')), '') is null then
    raise exception 'A chave idempotente do estorno é obrigatória.';
  end if;

  select * into v_topup
  from public.driver_wallet_topups
  where id = p_topup_id
  for update;
  if not found then raise exception 'Regularização não encontrada.'; end if;

  select * into v_existing
  from public.driver_wallet_entries
  where source_key = p_source_key;
  if found then
    select * into v_wallet from public.driver_wallets where driver_id = v_topup.driver_id;
    return jsonb_build_object(
      'required', true,
      'duplicate', true,
      'amount', abs(v_existing.amount),
      'entry', to_jsonb(v_existing),
      'wallet', to_jsonb(v_wallet)
    );
  end if;

  select * into v_original
  from public.driver_wallet_entries
  where source_key = 'driver-wallet-topup:' || v_topup.id::text;
  if not found then
    return jsonb_build_object(
      'required', false,
      'duplicate', false,
      'skipped', true,
      'reason', 'topup_credit_not_posted',
      'amount', 0
    );
  end if;

  v_already_refunded := round(greatest(coalesce(v_topup.refunded_amount, 0), 0), 2);
  if v_already_refunded + v_amount > v_topup.amount + 0.01 then
    raise exception 'O estorno acumulado da regularização supera o valor pago.';
  end if;

  v_result := public.post_driver_wallet_entry_internal(
    v_topup.driver_id,
    -v_amount,
    'topup_refund',
    p_source_key,
    'Estorno de regularização da carteira',
    null,
    null,
    jsonb_build_object(
      'topup_id', v_topup.id,
      'provider', v_topup.provider,
      'provider_payment_id', coalesce(v_topup.asaas_payment_id, v_topup.stripe_payment_intent_id),
      'refunded_amount', v_amount
    ),
    null
  );

  v_duplicate := coalesce((v_result ->> 'duplicate')::boolean, false);
  if not v_duplicate then
    update public.driver_wallets
    set total_topup_refunds = total_topup_refunds + v_amount,
        updated_at = now()
    where driver_id = v_topup.driver_id;
  end if;

  select * into v_wallet from public.driver_wallets where driver_id = v_topup.driver_id;
  return jsonb_build_object(
    'required', true,
    'duplicate', v_duplicate,
    'amount', v_amount,
    'wallet_result', v_result,
    'wallet', to_jsonb(v_wallet)
  );
end;
$$;

revoke all on function public.reverse_driver_wallet_topup_rpc(uuid,numeric,text)
  from public, anon, authenticated;
grant execute on function public.reverse_driver_wallet_topup_rpc(uuid,numeric,text)
  to service_role;

-- Reaplicações do mesmo webhook não podem somar novamente a reversão do repasse.
create or replace function public.reconcile_external_driver_payout_refund_rpc(
  p_driver_transfer_id uuid,
  p_amount numeric,
  p_source_key text,
  p_provider_refund_id text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_transfer public.driver_transfers;
  v_existing public.driver_wallet_entries;
  v_amount numeric(12,2);
  v_result jsonb;
  v_duplicate boolean := false;
begin
  if auth.role() <> 'service_role' then raise exception 'Apenas o backend financeiro.'; end if;
  if nullif(trim(coalesce(p_source_key, '')), '') is null then
    raise exception 'A chave idempotente do estorno é obrigatória.';
  end if;

  select * into v_transfer
  from public.driver_transfers
  where id = p_driver_transfer_id
  for update;
  if not found then raise exception 'Repasse não encontrado.'; end if;

  select * into v_existing from public.driver_wallet_entries where source_key = p_source_key;
  if found then
    return jsonb_build_object(
      'required', true,
      'duplicate', true,
      'amount', abs(v_existing.amount),
      'entry', to_jsonb(v_existing),
      'transfer', to_jsonb(v_transfer)
    );
  end if;

  v_amount := round(least(
    greatest(coalesce(p_amount, 0), 0),
    greatest(v_transfer.amount - v_transfer.reversed_amount, 0)
  ), 2);
  if v_amount < 0.01 then
    return jsonb_build_object('required', false, 'duplicate', true, 'amount', 0);
  end if;

  v_result := public.post_driver_wallet_entry_internal(
    v_transfer.driver_id,
    -v_amount,
    'admin_adjustment',
    p_source_key,
    'Recomposição após estorno de corrida já repassada via Pix',
    v_transfer.ride_id,
    v_transfer.id,
    jsonb_build_object(
      'provider', v_transfer.provider,
      'provider_refund_id', p_provider_refund_id,
      'refund_kind', 'external_payout'
    ),
    null
  );
  v_duplicate := coalesce((v_result ->> 'duplicate')::boolean, false);
  if v_duplicate then
    return v_result || jsonb_build_object('required', true, 'amount', v_amount, 'transfer', to_jsonb(v_transfer));
  end if;

  update public.driver_transfers
  set reversed_amount = least(amount, reversed_amount + v_amount),
      status = case
        when reversed_amount + v_amount >= amount - 0.009 then 'reversed'
        else 'partially_reversed'
      end,
      reversed_at = now(),
      updated_at = now()
  where id = v_transfer.id
  returning * into v_transfer;

  return v_result || jsonb_build_object(
    'required', true,
    'amount', v_amount,
    'transfer', to_jsonb(v_transfer)
  );
end;
$$;

revoke all on function public.reconcile_external_driver_payout_refund_rpc(uuid,numeric,text,text)
  from public, anon, authenticated;
grant execute on function public.reconcile_external_driver_payout_refund_rpc(uuid,numeric,text,text)
  to service_role;

create or replace function public.reverse_driver_wallet_recovery_rpc(
  p_driver_transfer_id uuid,
  p_amount numeric,
  p_source_key text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_transfer public.driver_transfers;
  v_existing public.driver_wallet_entries;
  v_remaining numeric(12,2);
  v_amount numeric(12,2);
  v_result jsonb;
  v_duplicate boolean := false;
begin
  if auth.role() <> 'service_role' then raise exception 'Apenas o backend financeiro.'; end if;
  if nullif(trim(coalesce(p_source_key, '')), '') is null then
    raise exception 'A chave idempotente do estorno é obrigatória.';
  end if;

  select * into v_transfer
  from public.driver_transfers
  where id = p_driver_transfer_id
  for update;
  if not found then raise exception 'Repasse não encontrado.'; end if;

  select * into v_existing from public.driver_wallet_entries where source_key = p_source_key;
  if found then
    return jsonb_build_object(
      'required', true,
      'duplicate', true,
      'amount', abs(v_existing.amount),
      'entry', to_jsonb(v_existing),
      'transfer', to_jsonb(v_transfer)
    );
  end if;

  v_remaining := greatest(0,
    coalesce(v_transfer.debt_recovered_amount, 0)
    - coalesce(v_transfer.debt_recovery_reversed_amount, 0)
  );
  v_amount := least(v_remaining, greatest(0, round(coalesce(p_amount, 0), 2)));
  if v_amount < 0.01 then
    return jsonb_build_object('required', false, 'duplicate', true, 'amount', 0);
  end if;

  v_result := public.post_driver_wallet_entry_internal(
    v_transfer.driver_id,
    -v_amount,
    'digital_recovery_reversal',
    p_source_key,
    'Recomposição da dívida após estorno de corrida digital',
    v_transfer.ride_id,
    v_transfer.id,
    jsonb_build_object('reversed_recovery_amount', v_amount),
    null
  );
  v_duplicate := coalesce((v_result ->> 'duplicate')::boolean, false);
  if v_duplicate then
    return v_result || jsonb_build_object('required', true, 'amount', v_amount, 'transfer', to_jsonb(v_transfer));
  end if;

  update public.driver_transfers
  set debt_recovery_reversed_amount = least(
        debt_recovered_amount,
        debt_recovery_reversed_amount + v_amount
      ),
      updated_at = now()
  where id = v_transfer.id
  returning * into v_transfer;

  return jsonb_build_object(
    'required', true,
    'duplicate', false,
    'amount', v_amount,
    'transfer', to_jsonb(v_transfer),
    'wallet_result', v_result
  );
end;
$$;

revoke all on function public.reverse_driver_wallet_recovery_rpc(uuid,numeric,text)
  from public, anon, authenticated;
grant execute on function public.reverse_driver_wallet_recovery_rpc(uuid,numeric,text)
  to service_role;

create or replace function public.register_unsettled_driver_payout_refund_rpc(
  p_driver_transfer_id uuid,
  p_amount numeric,
  p_source_key text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_transfer public.driver_transfers;
  v_existing public.driver_transfer_refund_actions;
  v_action public.driver_transfer_refund_actions;
  v_amount numeric(12,2);
  v_available numeric(12,2);
  v_pending numeric(12,2);
  v_action_type text;
  v_next_status text;
begin
  if auth.role() <> 'service_role' then raise exception 'Apenas o backend financeiro.'; end if;
  if nullif(trim(coalesce(p_source_key, '')), '') is null then
    raise exception 'A chave idempotente do estorno é obrigatória.';
  end if;

  select * into v_transfer
  from public.driver_transfers
  where id = p_driver_transfer_id
  for update;
  if not found then raise exception 'Repasse não encontrado.'; end if;

  select * into v_existing
  from public.driver_transfer_refund_actions
  where source_key = p_source_key;
  if found then
    return jsonb_build_object(
      'required', true,
      'duplicate', true,
      'amount', v_existing.amount,
      'action', to_jsonb(v_existing),
      'transfer', to_jsonb(v_transfer)
    );
  end if;

  if v_transfer.status = 'processing' then
    v_available := greatest(
      0,
      v_transfer.amount - v_transfer.reversed_amount - v_transfer.pending_refund_reconciliation_amount
    );
    v_action_type := 'pending_transfer';
  else
    v_available := greatest(0, v_transfer.amount - v_transfer.reversed_amount);
    v_action_type := 'withheld_before_transfer';
  end if;
  v_amount := round(least(greatest(coalesce(p_amount, 0), 0), v_available), 2);
  if v_amount < 0.01 then
    return jsonb_build_object('required', false, 'duplicate', true, 'amount', 0, 'transfer', to_jsonb(v_transfer));
  end if;

  if v_action_type = 'pending_transfer' then
    v_pending := round(v_transfer.pending_refund_reconciliation_amount + v_amount, 2);
    update public.driver_transfers
    set pending_refund_reconciliation_amount = v_pending,
        pending_refund_reference = 'asaas-transfer:' || id::text || ':pending-refund-total:' || round(v_pending * 100)::bigint::text,
        failure_code = 'refund_reconciliation_pending',
        updated_at = now()
    where id = v_transfer.id
    returning * into v_transfer;
  else
    v_next_status := case
      when v_transfer.amount - v_amount < 0.01 then
        case when v_transfer.debt_recovered_amount > 0 then 'wallet_settled' else 'reversed' end
      when v_transfer.status = 'failed' then 'failed'
      else 'requires_onboarding'
    end;
    update public.driver_transfers
    set amount = greatest(0, round(amount - v_amount, 2)),
        pre_transfer_refund_amount = pre_transfer_refund_amount + v_amount,
        status = v_next_status,
        updated_at = now()
    where id = v_transfer.id
    returning * into v_transfer;
  end if;

  insert into public.driver_transfer_refund_actions(
    driver_transfer_id, source_key, action_type, amount, metadata
  ) values (
    v_transfer.id,
    p_source_key,
    v_action_type,
    v_amount,
    jsonb_build_object('transfer_status', v_transfer.status)
  ) returning * into v_action;

  return jsonb_build_object(
    'required', true,
    'duplicate', false,
    'amount', v_amount,
    'pending', v_action_type = 'pending_transfer',
    'withheld_before_transfer', v_action_type = 'withheld_before_transfer',
    'action', to_jsonb(v_action),
    'transfer', to_jsonb(v_transfer)
  );
end;
$$;

revoke all on function public.register_unsettled_driver_payout_refund_rpc(uuid,numeric,text)
  from public, anon, authenticated;
grant execute on function public.register_unsettled_driver_payout_refund_rpc(uuid,numeric,text)
  to service_role;

create or replace function public.finalize_pending_driver_payout_refund_rpc(
  p_driver_transfer_id uuid,
  p_remote_status text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_transfer public.driver_transfers;
  v_pending numeric(12,2);
  v_reference text;
  v_result jsonb := '{}'::jsonb;
begin
  if auth.role() <> 'service_role' then raise exception 'Apenas o backend financeiro.'; end if;
  if p_remote_status not in ('transferred','failed') then
    return jsonb_build_object('required', false, 'ignored', true, 'remote_status', p_remote_status);
  end if;

  select * into v_transfer
  from public.driver_transfers
  where id = p_driver_transfer_id
  for update;
  if not found then raise exception 'Repasse não encontrado.'; end if;

  v_pending := round(greatest(coalesce(v_transfer.pending_refund_reconciliation_amount, 0), 0), 2);
  if v_pending < 0.01 then
    return jsonb_build_object('required', false, 'duplicate', true, 'transfer', to_jsonb(v_transfer));
  end if;
  v_reference := coalesce(
    nullif(v_transfer.pending_refund_reference, ''),
    'asaas-transfer:' || v_transfer.id::text || ':pending-refund-total:' || round(v_pending * 100)::bigint::text
  );

  if p_remote_status = 'transferred' then
    v_result := public.reconcile_external_driver_payout_refund_rpc(
      v_transfer.id,
      v_pending,
      v_reference,
      v_reference
    );
  else
    update public.driver_transfers
    set amount = greatest(0, round(amount - v_pending, 2)),
        pre_transfer_refund_amount = pre_transfer_refund_amount + v_pending,
        updated_at = now()
    where id = v_transfer.id
    returning * into v_transfer;
    v_result := jsonb_build_object(
      'required', true,
      'withheld_after_failed_transfer', true,
      'amount', v_pending
    );
  end if;

  update public.driver_transfers
  set pending_refund_reconciliation_amount = 0,
      pending_refund_reference = null,
      failure_code = case when failure_code = 'refund_reconciliation_pending' then null else failure_code end,
      updated_at = now()
  where id = v_transfer.id
  returning * into v_transfer;

  return v_result || jsonb_build_object(
    'finalized', true,
    'remote_status', p_remote_status,
    'transfer', to_jsonb(v_transfer)
  );
end;
$$;

revoke all on function public.finalize_pending_driver_payout_refund_rpc(uuid,text)
  from public, anon, authenticated;
grant execute on function public.finalize_pending_driver_payout_refund_rpc(uuid,text)
  to service_role;

-- ---------------------------------------------------------------------------
-- A liquidação da carteira deixa de escrever Stripe em um Pix Asaas.
-- ---------------------------------------------------------------------------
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

  update public.driver_wallet_topups
  set status = 'paid',
      stripe_payment_intent_id = case
        when provider = 'stripe' then coalesce(stripe_payment_intent_id, p_provider_payment_id)
        else stripe_payment_intent_id
      end,
      asaas_payment_id = case
        when provider = 'asaas' then coalesce(asaas_payment_id, p_provider_payment_id)
        else asaas_payment_id
      end,
      paid_at = coalesce(paid_at, now()),
      status_detail = case
        when provider = 'asaas' then 'Pagamento conciliado pelo Asaas'
        else 'Pagamento conciliado pela Stripe'
      end,
      provider_status = coalesce(provider_status, 'RECEIVED'),
      last_provider_sync_at = now(),
      reconciliation_error = null,
      updated_at = now()
  where id = v_topup.id
  returning * into v_topup;

  v_result := public.post_driver_wallet_entry_internal(
    v_topup.driver_id,
    v_topup.amount,
    'topup_payment',
    'driver-wallet-topup:' || v_topup.id::text,
    case when v_topup.method = 'pix'
      then 'Regularização da carteira por Pix'
      else 'Regularização da carteira por boleto' end,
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

-- ---------------------------------------------------------------------------
-- Relatório administrativo único de integridade financeira.
-- ---------------------------------------------------------------------------
create or replace function public.admin_financial_integrity_report_rpc(
  p_limit integer default 100
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 100), 1), 500);
  v_summary jsonb;
  v_issues jsonb;
begin
  if not public.is_admin() then
    raise exception 'Acesso restrito ao administrador.';
  end if;

  select jsonb_build_object(
    'webhook_queued', (select count(*) from public.payment_webhook_events where provider='asaas' and processing_status in ('queued','processing','retry','unmatched')),
    'webhook_dead_letter', (select count(*) from public.payment_webhook_events where provider='asaas' and processing_status='dead_letter'),
    'payment_missing_reference', (select count(*) from public.payment_transactions where provider='asaas' and status in ('pending','in_process','approved','refund_pending','partially_refunded') and (coalesce(provider_external_reference,'')='' or coalesce(external_reference,'')='')),
    'payment_missing_provider_id', (select count(*) from public.payment_transactions where provider='asaas' and status in ('in_process','approved','refund_pending','partially_refunded','refunded') and coalesce(provider_payment_id,'')=''),
    'approved_not_reflected', (
      select count(*) from public.payment_transactions pt
      where pt.provider='asaas' and pt.status='approved'
        and (
          (pt.ride_request_id is not null and exists(select 1 from public.ride_requests rr where rr.id=pt.ride_request_id and coalesce(rr.payment_status,'') <> 'paid'))
          or (pt.ride_id is not null and exists(select 1 from public.rides r where r.id=pt.ride_id and coalesce(r.payment_status,'') <> 'paid'))
        )
    ),
    'topup_paid_without_ledger', (
      select count(*) from public.driver_wallet_topups t
      where t.status='paid' and not exists(
        select 1 from public.driver_wallet_entries e
        where e.source_key='driver-wallet-topup:' || t.id::text
      )
    ),
    'topup_refund_without_ledger', (
      select count(*)
      from public.driver_wallet_topups t
      where coalesce(t.refunded_amount, 0) > 0
        and coalesce((
          select sum(abs(e.amount))
          from public.driver_wallet_entries e
          where e.entry_type='topup_refund'
            and e.metadata ->> 'topup_id' = t.id::text
        ), 0) + 0.01 < t.refunded_amount
    ),
    'transfer_refund_pending_stale', (
      select count(*) from public.driver_transfers
      where pending_refund_reconciliation_amount > 0
        and updated_at < now() - interval '30 minutes'
    ),
    'refund_pending_stale', (select count(*) from public.payment_transactions where status='refund_pending' and updated_at < now() - interval '30 minutes'),
    'creation_lock_stale', (
      select count(*) from public.payment_transactions
      where provider='asaas' and provider_preference_id is not null
        and provider_payment_id is null and updated_at < now() - interval '5 minutes'
    ),
    'reconciliation_errors', (
      (select count(*) from public.payment_transactions where provider='asaas' and reconciliation_error is not null)
      + (select count(*) from public.driver_wallet_topups where provider='asaas' and reconciliation_error is not null)
      + (select count(*) from public.driver_transfers where provider='asaas' and reconciliation_error is not null)
    )
  ) into v_summary;

  with issue_rows as (
    select 'webhook'::text as entity, e.id::text as entity_id,
      case when e.processing_status='dead_letter' then 'critical' else 'warning' end as severity,
      'Evento Asaas ' || e.processing_status as title,
      coalesce(e.processing_error, e.event_type, 'Evento aguardando processamento') as detail,
      e.created_at
    from public.payment_webhook_events e
    where e.provider='asaas' and e.processing_status in ('queued','processing','retry','unmatched','dead_letter')

    union all

    select 'payment_transaction', pt.id::text,
      case when pt.status='approved' then 'critical' else 'warning' end,
      'Transação Asaas requer conciliação',
      concat_ws(' · ', 'status=' || pt.status, 'gateway=' || coalesce(pt.provider_status,'sem_status'), coalesce(pt.reconciliation_error,'')),
      pt.created_at
    from public.payment_transactions pt
    where pt.provider='asaas' and (
      pt.reconciliation_error is not null
      or coalesce(pt.provider_external_reference,'')=''
      or (pt.status in ('in_process','approved','refund_pending','partially_refunded','refunded') and coalesce(pt.provider_payment_id,'')='')
      or (pt.status='refund_pending' and pt.updated_at < now() - interval '30 minutes')
      or (pt.status='approved' and (
        (pt.ride_request_id is not null and exists(select 1 from public.ride_requests rr where rr.id=pt.ride_request_id and coalesce(rr.payment_status,'') <> 'paid'))
        or (pt.ride_id is not null and exists(select 1 from public.rides r where r.id=pt.ride_id and coalesce(r.payment_status,'') <> 'paid'))
      ))
    )

    union all

    select 'driver_wallet_topup', t.id::text,
      case when t.status='paid' then 'critical' else 'warning' end,
      'Regularização da carteira requer conciliação',
      concat_ws(' · ', 'status=' || t.status, 'gateway=' || coalesce(t.provider_status,'sem_status'), coalesce(t.reconciliation_error,'')),
      t.created_at
    from public.driver_wallet_topups t
    where t.provider='asaas' and (
      t.reconciliation_error is not null
      or (t.status in ('processing','paid','refund_pending','partially_refunded','refunded') and coalesce(t.asaas_payment_id,'')='')
      or (t.status='paid' and not exists(select 1 from public.driver_wallet_entries e where e.source_key='driver-wallet-topup:' || t.id::text))
      or (coalesce(t.refunded_amount, 0) > 0 and coalesce((
        select sum(abs(e.amount)) from public.driver_wallet_entries e
        where e.entry_type='topup_refund' and e.metadata ->> 'topup_id'=t.id::text
      ), 0) + 0.01 < t.refunded_amount)
    )

    union all

    select 'driver_transfer', dt.id::text,
      case when dt.status in ('failed','reversed','partially_reversed') then 'warning' else 'info' end,
      'Repasse Asaas requer conferência',
      concat_ws(' · ', 'status=' || dt.status, 'gateway=' || coalesce(dt.provider_status,'sem_status'), coalesce(dt.reconciliation_error,'')),
      dt.created_at
    from public.driver_transfers dt
    where dt.provider='asaas' and (
      dt.reconciliation_error is not null
      or (dt.status in ('processing','transferred','reversed','partially_reversed') and coalesce(dt.asaas_transfer_id,'')='')
      or (dt.pending_refund_reconciliation_amount > 0 and dt.updated_at < now() - interval '30 minutes')
    )
  ), limited as (
    select * from issue_rows order by
      case severity when 'critical' then 1 when 'warning' then 2 else 3 end,
      created_at asc
    limit v_limit
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'entity', entity,
    'entity_id', entity_id,
    'severity', severity,
    'title', title,
    'detail', detail,
    'created_at', created_at
  )), '[]'::jsonb) into v_issues from limited;

  return jsonb_build_object(
    'generated_at', now(),
    'summary', v_summary,
    'issues', v_issues
  );
end;
$$;

revoke all on function public.admin_financial_integrity_report_rpc(integer)
  from public, anon, authenticated;
grant execute on function public.admin_financial_integrity_report_rpc(integer)
  to authenticated, service_role;

comment on function public.admin_financial_integrity_report_rpc(integer) is
  'Hotfix 10.46.6: diagnóstico de webhooks, pagamentos, carteira e repasses multigateway.';

notify pgrst, 'reload schema';
