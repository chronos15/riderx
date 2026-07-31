-- Rider X - Etapa 10.45
-- Carteira centralizada do motorista, cobrança das taxas de corridas físicas,
-- compensação automática em corridas digitais e regularização por Pix/Boleto.
-- Implementação aditiva: preserva os fluxos de corrida e pagamentos existentes.

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Configuração operacional
-- ---------------------------------------------------------------------------
alter table public.platform_operation_settings
  add column if not exists driver_wallet_enabled boolean not null default false,
  add column if not exists driver_wallet_activated_at timestamptz,
  add column if not exists driver_wallet_warning_limit numeric(12,2) not null default 60,
  add column if not exists driver_wallet_negative_limit numeric(12,2) not null default 100,
  add column if not exists driver_wallet_topup_min_amount numeric(12,2) not null default 10,
  add column if not exists driver_wallet_pix_enabled boolean not null default true,
  add column if not exists driver_wallet_boleto_enabled boolean not null default true,
  add column if not exists driver_wallet_auto_recovery boolean not null default true;

create or replace function public.validate_driver_wallet_settings()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    new.driver_wallet_activated_at := case
      when coalesce(new.driver_wallet_enabled, false) then now()
      else null
    end;
  elsif new.driver_wallet_enabled is distinct from old.driver_wallet_enabled then
    new.driver_wallet_activated_at := case
      when new.driver_wallet_enabled then now()
      else null
    end;
  else
    -- O instante de corte é controlado pelo banco, não pelo front-end.
    new.driver_wallet_activated_at := old.driver_wallet_activated_at;
  end if;

  if new.driver_wallet_warning_limit < 0 then
    raise exception 'O limite de aviso da carteira não pode ser negativo.';
  end if;
  if new.driver_wallet_negative_limit <= 0 then
    raise exception 'O limite negativo da carteira deve ser maior que zero.';
  end if;
  if new.driver_wallet_warning_limit > new.driver_wallet_negative_limit then
    raise exception 'O limite de aviso não pode superar o limite de bloqueio.';
  end if;
  if new.driver_wallet_topup_min_amount <= 0 then
    raise exception 'O valor mínimo de regularização deve ser maior que zero.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_validate_driver_wallet_settings on public.platform_operation_settings;
create trigger trg_validate_driver_wallet_settings
before insert or update of
  driver_wallet_enabled,
  driver_wallet_activated_at,
  driver_wallet_warning_limit,
  driver_wallet_negative_limit,
  driver_wallet_topup_min_amount,
  driver_wallet_pix_enabled,
  driver_wallet_boleto_enabled,
  driver_wallet_auto_recovery
on public.platform_operation_settings
for each row execute function public.validate_driver_wallet_settings();

-- ---------------------------------------------------------------------------
-- Carteira e razão imutável
-- Saldo positivo = crédito interno. Saldo negativo = dívida com a plataforma.
-- ---------------------------------------------------------------------------
create table if not exists public.driver_wallets (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null unique references public.drivers(id) on delete cascade,
  currency text not null default 'BRL' check (currency = 'BRL'),
  balance numeric(12,2) not null default 0,
  status text not null default 'normal'
    check (status in ('normal','warning','blocked','recovery_only')),
  recovery_mode_enabled boolean not null default false,
  total_platform_fees numeric(12,2) not null default 0,
  total_recovered_from_digital numeric(12,2) not null default 0,
  total_topups numeric(12,2) not null default 0,
  total_admin_adjustments numeric(12,2) not null default 0,
  blocked_at timestamptz,
  last_activity_at timestamptz,
  state_version integer not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_driver_wallets_status_balance
  on public.driver_wallets(status, balance);

create table if not exists public.driver_wallet_entries (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references public.drivers(id) on delete cascade,
  ride_id uuid references public.rides(id) on delete set null,
  driver_transfer_id uuid references public.driver_transfers(id) on delete set null,
  entry_type text not null check (entry_type in (
    'physical_platform_fee',
    'digital_debt_recovery',
    'digital_recovery_reversal',
    'topup_payment',
    'admin_adjustment'
  )),
  amount numeric(12,2) not null check (amount <> 0),
  balance_after numeric(12,2) not null,
  source_key text not null unique,
  description text,
  metadata jsonb not null default '{}'::jsonb,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists idx_driver_wallet_entries_driver_created
  on public.driver_wallet_entries(driver_id, created_at desc);
create index if not exists idx_driver_wallet_entries_ride
  on public.driver_wallet_entries(ride_id)
  where ride_id is not null;

create table if not exists public.driver_wallet_topups (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references public.drivers(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  method text not null check (method in ('pix','boleto')),
  provider text not null default 'stripe' check (provider = 'stripe'),
  amount numeric(12,2) not null check (amount > 0),
  currency text not null default 'BRL' check (currency = 'BRL'),
  status text not null default 'pending'
    check (status in ('pending','processing','paid','failed','expired','cancelled')),
  idempotency_key text not null unique,
  stripe_payment_intent_id text unique,
  stripe_checkout_session_id text unique,
  checkout_url text,
  pix_qr_code text,
  pix_qr_code_image text,
  boleto_number text,
  boleto_pdf_url text,
  boleto_hosted_url text,
  status_detail text,
  raw_response jsonb not null default '{}'::jsonb,
  expires_at timestamptz,
  paid_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_driver_wallet_topups_driver_created
  on public.driver_wallet_topups(driver_id, created_at desc);
create index if not exists idx_driver_wallet_topups_status_created
  on public.driver_wallet_topups(status, created_at);

alter table public.driver_wallets enable row level security;
alter table public.driver_wallet_entries enable row level security;
alter table public.driver_wallet_topups enable row level security;

drop policy if exists driver_wallets_owner_select on public.driver_wallets;
create policy driver_wallets_owner_select
on public.driver_wallets for select to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = driver_wallets.driver_id and d.user_id = auth.uid()
  )
);

drop policy if exists driver_wallet_entries_owner_select on public.driver_wallet_entries;
create policy driver_wallet_entries_owner_select
on public.driver_wallet_entries for select to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = driver_wallet_entries.driver_id and d.user_id = auth.uid()
  )
);

drop policy if exists driver_wallet_topups_owner_select on public.driver_wallet_topups;
create policy driver_wallet_topups_owner_select
on public.driver_wallet_topups for select to authenticated
using (user_id = auth.uid() or public.is_admin());

revoke insert, update, delete on public.driver_wallets from anon, authenticated;
revoke insert, update, delete on public.driver_wallet_entries from anon, authenticated;
revoke insert, update, delete on public.driver_wallet_topups from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Transferências passam a registrar valor bruto, retenção e valor líquido.
-- A coluna amount continua representando o valor efetivamente transferido.
-- ---------------------------------------------------------------------------
alter table public.driver_transfers
  add column if not exists gross_amount numeric(12,2),
  add column if not exists debt_recovered_amount numeric(12,2) not null default 0,
  add column if not exists debt_recovery_reversed_amount numeric(12,2) not null default 0;

update public.driver_transfers
set gross_amount = coalesce(gross_amount, amount)
where gross_amount is null;

alter table public.driver_transfers
  alter column gross_amount set not null;

alter table public.driver_transfers
  drop constraint if exists driver_transfers_status_check;
alter table public.driver_transfers
  add constraint driver_transfers_status_check
  check (status in (
    'pending','requires_onboarding','processing','transferred','failed',
    'partially_reversed','reversed','wallet_settled'
  ));

alter table public.driver_transfers
  drop constraint if exists driver_transfers_wallet_amounts_check;
alter table public.driver_transfers
  add constraint driver_transfers_wallet_amounts_check check (
    gross_amount >= 0
    and debt_recovered_amount >= 0
    and debt_recovery_reversed_amount >= 0
    and debt_recovered_amount <= gross_amount + 0.01
    and debt_recovery_reversed_amount <= debt_recovered_amount + 0.01
  );

-- ---------------------------------------------------------------------------
-- Helpers internos e atualização de status
-- ---------------------------------------------------------------------------
create or replace function public.ensure_driver_wallet_internal(p_driver_id uuid)
returns public.driver_wallets
language plpgsql
security definer
set search_path = public
as $$
declare
  v_wallet public.driver_wallets;
begin
  insert into public.driver_wallets(driver_id)
  values (p_driver_id)
  on conflict (driver_id) do nothing;

  select * into v_wallet
  from public.driver_wallets
  where driver_id = p_driver_id;

  return v_wallet;
end;
$$;

revoke all on function public.ensure_driver_wallet_internal(uuid) from public, anon, authenticated;
grant execute on function public.ensure_driver_wallet_internal(uuid) to service_role;

create or replace function public.refresh_driver_wallet_state_internal(p_driver_id uuid)
returns public.driver_wallets
language plpgsql
security definer
set search_path = public
as $$
declare
  v_wallet public.driver_wallets;
  v_settings public.platform_operation_settings;
  v_status text;
  v_recovery boolean;
begin
  perform public.ensure_driver_wallet_internal(p_driver_id);

  select * into v_wallet
  from public.driver_wallets
  where driver_id = p_driver_id
  for update;

  select * into v_settings
  from public.platform_operation_settings
  where id = 1;

  if coalesce(v_settings.driver_wallet_enabled, false) is false then
    v_status := 'normal';
    v_recovery := false;
  elsif v_wallet.balance >= 0 then
    v_status := 'normal';
    v_recovery := false;
  elsif v_wallet.recovery_mode_enabled
    and exists (
      select 1 from public.driver_connect_accounts a
      where a.driver_id = p_driver_id
        and a.provider = 'stripe'
        and a.details_submitted
        and a.transfers_enabled
        and a.onboarding_status = 'enabled'
    ) then
    v_status := 'recovery_only';
    v_recovery := true;
  elsif abs(v_wallet.balance) >= v_settings.driver_wallet_negative_limit
    and coalesce(v_settings.driver_wallet_auto_recovery, true)
    and exists (
      select 1 from public.driver_connect_accounts a
      where a.driver_id = p_driver_id
        and a.provider = 'stripe'
        and a.details_submitted
        and a.transfers_enabled
        and a.onboarding_status = 'enabled'
    ) then
    v_status := 'recovery_only';
    v_recovery := true;
  elsif abs(v_wallet.balance) >= v_settings.driver_wallet_negative_limit then
    v_status := 'blocked';
    v_recovery := false;
  elsif abs(v_wallet.balance) >= v_settings.driver_wallet_warning_limit then
    v_status := 'warning';
    v_recovery := false;
  else
    v_status := 'normal';
    v_recovery := false;
  end if;

  -- Evita escrita e eventos Realtime a cada simples consulta de saldo.
  -- O state_version só avança quando o estado efetivamente muda.
  if v_wallet.status is distinct from v_status
     or v_wallet.recovery_mode_enabled is distinct from v_recovery
     or (v_status = 'blocked' and v_wallet.blocked_at is null)
     or (v_status <> 'blocked' and v_wallet.blocked_at is not null) then
    update public.driver_wallets
    set status = v_status,
        recovery_mode_enabled = v_recovery,
        blocked_at = case
          when v_status = 'blocked' then coalesce(blocked_at, now())
          else null
        end,
        state_version = state_version + 1,
        updated_at = now()
    where id = v_wallet.id
    returning * into v_wallet;
  end if;

  if v_status = 'blocked' then
    update public.drivers
    set is_online = false, updated_at = now()
    where id = p_driver_id and is_online is true;

    update public.ride_offers
    set status = 'expired', responded_at = coalesce(responded_at, now())
    where driver_id = p_driver_id and status = 'pending';
  elsif v_status = 'recovery_only' then
    update public.ride_offers ro
    set status = 'expired', responded_at = coalesce(ro.responded_at, now())
    from public.ride_requests rr
    where ro.driver_id = p_driver_id
      and ro.ride_request_id = rr.id
      and ro.status = 'pending'
      and not (
        rr.payment_channel = 'online'
        and rr.payment_timing = 'prepaid'
        and rr.payment_method in ('pix','card')
      );
  end if;

  return v_wallet;
end;
$$;

revoke all on function public.refresh_driver_wallet_state_internal(uuid) from public, anon, authenticated;
grant execute on function public.refresh_driver_wallet_state_internal(uuid) to service_role;

-- Mudanças de ativação ou limites entram em vigor imediatamente para carteiras
-- existentes, sem criar lançamentos retroativos.
create or replace function public.refresh_driver_wallets_after_settings_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver_id uuid;
begin
  if old.driver_wallet_enabled is not distinct from new.driver_wallet_enabled
     and old.driver_wallet_warning_limit is not distinct from new.driver_wallet_warning_limit
     and old.driver_wallet_negative_limit is not distinct from new.driver_wallet_negative_limit
     and old.driver_wallet_auto_recovery is not distinct from new.driver_wallet_auto_recovery then
    return new;
  end if;

  for v_driver_id in select driver_id from public.driver_wallets loop
    perform public.refresh_driver_wallet_state_internal(v_driver_id);
  end loop;
  return new;
end;
$$;

revoke all on function public.refresh_driver_wallets_after_settings_change()
  from public, anon, authenticated;

-- Nome com prefixo zz para executar depois da validação dos limites.
drop trigger if exists zz_trg_refresh_driver_wallets_after_settings on public.platform_operation_settings;
create trigger zz_trg_refresh_driver_wallets_after_settings
after update of
  driver_wallet_enabled,
  driver_wallet_warning_limit,
  driver_wallet_negative_limit,
  driver_wallet_auto_recovery
on public.platform_operation_settings
for each row execute function public.refresh_driver_wallets_after_settings_change();

create or replace function public.post_driver_wallet_entry_internal(
  p_driver_id uuid,
  p_amount numeric,
  p_entry_type text,
  p_source_key text,
  p_description text default null,
  p_ride_id uuid default null,
  p_driver_transfer_id uuid default null,
  p_metadata jsonb default '{}'::jsonb,
  p_created_by uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_wallet public.driver_wallets;
  v_existing public.driver_wallet_entries;
  v_balance numeric(12,2);
  v_entry public.driver_wallet_entries;
begin
  if coalesce(p_amount, 0) = 0 then
    raise exception 'O lançamento da carteira precisa ter valor diferente de zero.';
  end if;
  if nullif(trim(coalesce(p_source_key, '')), '') is null then
    raise exception 'A chave de origem da carteira é obrigatória.';
  end if;

  select * into v_existing
  from public.driver_wallet_entries
  where source_key = p_source_key;
  if found then
    select * into v_wallet from public.driver_wallets where driver_id = p_driver_id;
    return jsonb_build_object(
      'duplicate', true,
      'entry', to_jsonb(v_existing),
      'wallet', to_jsonb(v_wallet)
    );
  end if;

  perform public.ensure_driver_wallet_internal(p_driver_id);
  select * into v_wallet
  from public.driver_wallets
  where driver_id = p_driver_id
  for update;

  v_balance := round((v_wallet.balance + p_amount)::numeric, 2);

  insert into public.driver_wallet_entries(
    driver_id, ride_id, driver_transfer_id, entry_type, amount,
    balance_after, source_key, description, metadata, created_by
  ) values (
    p_driver_id, p_ride_id, p_driver_transfer_id, p_entry_type, round(p_amount, 2),
    v_balance, p_source_key, p_description, coalesce(p_metadata, '{}'::jsonb), p_created_by
  ) returning * into v_entry;

  update public.driver_wallets
  set balance = v_balance,
      total_platform_fees = total_platform_fees + case
        when p_entry_type = 'physical_platform_fee' then abs(p_amount) else 0 end,
      total_recovered_from_digital = total_recovered_from_digital + case
        when p_entry_type = 'digital_debt_recovery' then greatest(p_amount, 0) else 0 end,
      total_topups = total_topups + case
        when p_entry_type = 'topup_payment' then greatest(p_amount, 0) else 0 end,
      total_admin_adjustments = total_admin_adjustments + case
        when p_entry_type = 'admin_adjustment' then p_amount else 0 end,
      last_activity_at = now(),
      updated_at = now()
  where id = v_wallet.id;

  v_wallet := public.refresh_driver_wallet_state_internal(p_driver_id);

  return jsonb_build_object(
    'duplicate', false,
    'entry', to_jsonb(v_entry),
    'wallet', to_jsonb(v_wallet)
  );
exception
  when unique_violation then
    select * into v_existing from public.driver_wallet_entries where source_key = p_source_key;
    select * into v_wallet from public.driver_wallets where driver_id = p_driver_id;
    return jsonb_build_object(
      'duplicate', true,
      'entry', to_jsonb(v_existing),
      'wallet', to_jsonb(v_wallet)
    );
end;
$$;

revoke all on function public.post_driver_wallet_entry_internal(
  uuid,numeric,text,text,text,uuid,uuid,jsonb,uuid
) from public, anon, authenticated;
grant execute on function public.post_driver_wallet_entry_internal(
  uuid,numeric,text,text,text,uuid,uuid,jsonb,uuid
) to service_role;

-- ---------------------------------------------------------------------------
-- Corridas físicas: taxa da plataforma vira saldo negativo após conclusão e
-- confirmação do recebimento pelo motorista.
-- ---------------------------------------------------------------------------
create or replace function public.charge_physical_ride_platform_fee_to_wallet()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_enabled boolean := false;
  v_activated_at timestamptz;
  v_accounting_time timestamptz;
begin
  select
    coalesce(driver_wallet_enabled, false),
    driver_wallet_activated_at
  into v_enabled, v_activated_at
  from public.platform_operation_settings
  where id = 1;

  v_accounting_time := coalesce(
    new.paid_at,
    new.payment_confirmed_at,
    new.finished_at,
    new.created_at
  );

  if v_enabled
     and v_activated_at is not null
     and v_accounting_time >= v_activated_at
     and new.driver_id is not null
     and new.status = 'completed'
     and new.payment_channel = 'physical'
     and new.payment_status = 'paid'
     and coalesce(new.platform_fee, 0) > 0 then
    perform public.post_driver_wallet_entry_internal(
      new.driver_id,
      -abs(new.platform_fee),
      'physical_platform_fee',
      'ride:' || new.id::text || ':physical-platform-fee',
      'Taxa da plataforma da corrida recebida fisicamente',
      new.id,
      null,
      jsonb_build_object(
        'payment_method', new.payment_method,
        'payment_channel', new.payment_channel,
        'final_price', new.final_price,
        'platform_fee', new.platform_fee,
        'wallet_activated_at', v_activated_at
      ),
      null
    );
  end if;
  return new;
end;
$$;

drop trigger if exists zz_trg_charge_physical_ride_platform_fee on public.rides;
create trigger zz_trg_charge_physical_ride_platform_fee
after insert or update of status, payment_status, payment_channel, platform_fee
on public.rides
for each row execute function public.charge_physical_ride_platform_fee_to_wallet();

-- ---------------------------------------------------------------------------
-- Compensação automática antes do repasse digital
-- ---------------------------------------------------------------------------
create or replace function public.apply_driver_wallet_recovery_rpc(
  p_ride_id uuid,
  p_gross_amount numeric
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ride public.rides;
  v_wallet public.driver_wallets;
  v_settings public.platform_operation_settings;
  v_existing public.driver_wallet_entries;
  v_gross numeric(12,2) := greatest(0, round(coalesce(p_gross_amount, 0), 2));
  v_debt numeric(12,2);
  v_recovered numeric(12,2) := 0;
  v_result jsonb;
begin
  perform pg_advisory_xact_lock(hashtextextended('driver-wallet-recovery:' || p_ride_id::text, 1045));

  select * into v_ride from public.rides where id = p_ride_id;
  if not found or v_ride.driver_id is null then
    raise exception 'Corrida ou motorista inválido para compensação.';
  end if;
  if v_ride.status <> 'completed'
     or v_ride.payment_channel <> 'online'
     or v_ride.payment_timing <> 'prepaid'
     or v_ride.payment_status <> 'paid' then
    raise exception 'A compensação da carteira exige corrida digital concluída e paga.';
  end if;
  if abs(v_gross - greatest(0, round(coalesce(v_ride.driver_earning, 0), 2))) > 0.01 then
    raise exception 'O valor bruto diverge do ganho registrado para o motorista.';
  end if;

  select * into v_existing
  from public.driver_wallet_entries
  where source_key = 'ride:' || p_ride_id::text || ':digital-debt-recovery';
  if found then
    v_recovered := greatest(0, v_existing.amount);
    return jsonb_build_object(
      'duplicate', true,
      'gross_amount', v_gross,
      'debt_recovered_amount', v_recovered,
      'net_amount', greatest(0, v_gross - v_recovered),
      'entry', to_jsonb(v_existing)
    );
  end if;

  perform public.ensure_driver_wallet_internal(v_ride.driver_id);
  select * into v_wallet
  from public.driver_wallets
  where driver_id = v_ride.driver_id
  for update;
  select * into v_settings from public.platform_operation_settings where id = 1;

  v_debt := greatest(0, -v_wallet.balance);
  -- Toda corrida digital deve compensar a dívida quando a carteira está ativa.
  -- driver_wallet_auto_recovery controla a entrada automática no modo
  -- recovery_only no limite, não a contabilização centralizada da dívida.
  if coalesce(v_settings.driver_wallet_enabled, false) then
    v_recovered := least(v_gross, v_debt);
  end if;

  if v_recovered > 0 then
    v_result := public.post_driver_wallet_entry_internal(
      v_ride.driver_id,
      v_recovered,
      'digital_debt_recovery',
      'ride:' || p_ride_id::text || ':digital-debt-recovery',
      'Compensação automática com ganho de corrida digital',
      p_ride_id,
      null,
      jsonb_build_object('gross_amount', v_gross, 'recovered_amount', v_recovered),
      null
    );
  end if;

  return jsonb_build_object(
    'duplicate', false,
    'gross_amount', v_gross,
    'debt_recovered_amount', v_recovered,
    'net_amount', greatest(0, v_gross - v_recovered),
    'wallet_result', v_result
  );
end;
$$;

revoke all on function public.apply_driver_wallet_recovery_rpc(uuid,numeric) from public, anon, authenticated;
grant execute on function public.apply_driver_wallet_recovery_rpc(uuid,numeric) to service_role;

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
  v_remaining numeric(12,2);
  v_amount numeric(12,2);
  v_result jsonb;
begin
  select * into v_transfer
  from public.driver_transfers
  where id = p_driver_transfer_id
  for update;
  if not found then raise exception 'Repasse não encontrado.'; end if;

  v_remaining := greatest(0,
    coalesce(v_transfer.debt_recovered_amount, 0)
    - coalesce(v_transfer.debt_recovery_reversed_amount, 0)
  );
  v_amount := least(v_remaining, greatest(0, round(coalesce(p_amount, 0), 2)));
  if v_amount <= 0 then
    return jsonb_build_object('required', false, 'duplicate', true);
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

-- ---------------------------------------------------------------------------
-- Regularização Pix/Boleto
-- ---------------------------------------------------------------------------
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
  if v_method not in ('pix','boleto') then
    raise exception 'Forma de regularização inválida.';
  end if;
  if v_method = 'pix' and not v_settings.driver_wallet_pix_enabled then
    raise exception 'A regularização por Pix está desativada.';
  end if;
  if v_method = 'boleto' and not v_settings.driver_wallet_boleto_enabled then
    raise exception 'A regularização por boleto está desativada.';
  end if;
  v_provider_min := case when v_method = 'boleto' then 5.00 else 0.50 end;
  if v_amount < v_provider_min then
    raise exception 'O valor mínimo aceito pela Stripe para % é R$ %.',
      case when v_method = 'boleto' then 'boleto' else 'Pix' end,
      to_char(v_provider_min, 'FM999999990D00');
  end if;

  perform public.ensure_driver_wallet_internal(v_driver.id);
  select * into v_wallet from public.driver_wallets where driver_id = v_driver.id for update;
  v_debt := greatest(0, -v_wallet.balance);
  if v_debt <= 0 then raise exception 'Não existe saldo devedor para regularizar.'; end if;
  if v_amount < least(v_settings.driver_wallet_topup_min_amount, v_debt) then
    raise exception 'O valor mínimo para regularização é R$ %.',
      to_char(least(v_settings.driver_wallet_topup_min_amount, v_debt), 'FM999999990D00');
  end if;
  -- Quando a dívida é menor que o mínimo do provedor, aceita somente o
  -- mínimo técnico e transforma a diferença em pequeno crédito interno.
  v_max_amount := greatest(v_debt, v_provider_min);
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
    driver_id, user_id, method, amount, idempotency_key
  ) values (
    v_driver.id, auth.uid(), v_method, v_amount, p_idempotency_key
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
      stripe_payment_intent_id = coalesce(stripe_payment_intent_id, p_provider_payment_id),
      paid_at = coalesce(paid_at, now()),
      status_detail = 'Pagamento conciliado pela Stripe',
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
-- Consulta do motorista e modo de recuperação digital
-- ---------------------------------------------------------------------------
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
  v_entries jsonb;
  v_topups jsonb;
  v_connect public.driver_connect_accounts;
begin
  select * into v_driver from public.drivers where user_id = auth.uid() limit 1;
  if not found then raise exception 'Motorista não encontrado.'; end if;

  perform public.ensure_driver_wallet_internal(v_driver.id);
  v_wallet := public.refresh_driver_wallet_state_internal(v_driver.id);
  select * into v_settings from public.platform_operation_settings where id = 1;
  select * into v_connect from public.driver_connect_accounts where driver_id = v_driver.id and provider = 'stripe' limit 1;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', e.id,
    'ride_id', e.ride_id,
    'entry_type', e.entry_type,
    'amount', e.amount,
    'balance_after', e.balance_after,
    'description', e.description,
    'metadata', e.metadata,
    'created_at', e.created_at
  ) order by e.created_at desc), '[]'::jsonb)
  into v_entries
  from (
    select * from public.driver_wallet_entries
    where driver_id = v_driver.id
    order by created_at desc limit 50
  ) e;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', t.id,
    'method', t.method,
    'amount', t.amount,
    'status', t.status,
    'checkout_url', t.checkout_url,
    'pix_qr_code', t.pix_qr_code,
    'pix_qr_code_image', t.pix_qr_code_image,
    'boleto_number', t.boleto_number,
    'boleto_pdf_url', t.boleto_pdf_url,
    'boleto_hosted_url', t.boleto_hosted_url,
    'expires_at', t.expires_at,
    'paid_at', t.paid_at,
    'created_at', t.created_at
  ) order by t.created_at desc), '[]'::jsonb)
  into v_topups
  from (
    select * from public.driver_wallet_topups
    where driver_id = v_driver.id
    order by created_at desc limit 20
  ) t;

  return jsonb_build_object(
    'enabled', coalesce(v_settings.driver_wallet_enabled, false),
    'wallet', to_jsonb(v_wallet),
    'balance', v_wallet.balance,
    'debt_balance', greatest(0, -v_wallet.balance),
    'credit_balance', greatest(0, v_wallet.balance),
    'status', v_wallet.status,
    'recovery_mode_enabled', v_wallet.recovery_mode_enabled,
    'can_go_online', v_wallet.status <> 'blocked',
    'digital_recovery_available',
      coalesce(v_connect.transfers_enabled, false)
      and coalesce(v_connect.onboarding_status, '') = 'enabled',
    'limits', jsonb_build_object(
      'warning', v_settings.driver_wallet_warning_limit,
      'blocked', v_settings.driver_wallet_negative_limit,
      'topup_min', v_settings.driver_wallet_topup_min_amount
    ),
    'methods', jsonb_build_object(
      'pix', v_settings.driver_wallet_pix_enabled,
      'boleto', v_settings.driver_wallet_boleto_enabled
    ),
    'entries', v_entries,
    'topups', v_topups
  );
end;
$$;

revoke all on function public.get_my_driver_wallet_rpc() from public;
grant execute on function public.get_my_driver_wallet_rpc() to authenticated;

create or replace function public.activate_my_driver_wallet_recovery_rpc(
  p_enabled boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_wallet public.driver_wallets;
  v_connect public.driver_connect_accounts;
begin
  select * into v_driver from public.drivers where user_id = auth.uid() limit 1;
  if not found then raise exception 'Motorista não encontrado.'; end if;
  perform public.ensure_driver_wallet_internal(v_driver.id);
  select * into v_wallet from public.driver_wallets where driver_id = v_driver.id for update;

  if p_enabled then
    if v_wallet.balance >= 0 then
      raise exception 'Não existe saldo devedor para ativar o modo de recuperação.';
    end if;
    select * into v_connect from public.driver_connect_accounts where driver_id = v_driver.id and provider = 'stripe' limit 1;
    if not found
       or not coalesce(v_connect.transfers_enabled, false)
       or v_connect.onboarding_status <> 'enabled' then
      raise exception 'Conclua os recebimentos Stripe antes de ativar corridas digitais.';
    end if;
  else
    if abs(least(v_wallet.balance, 0)) >= (
      select driver_wallet_negative_limit from public.platform_operation_settings where id = 1
    ) then
      raise exception 'Regularize o saldo antes de desativar o modo de recuperação.';
    end if;
  end if;

  update public.driver_wallets
  set recovery_mode_enabled = p_enabled,
      updated_at = now()
  where id = v_wallet.id;

  v_wallet := public.refresh_driver_wallet_state_internal(v_driver.id);
  return public.get_my_driver_wallet_rpc();
end;
$$;

revoke all on function public.activate_my_driver_wallet_recovery_rpc(boolean) from public;
grant execute on function public.activate_my_driver_wallet_recovery_rpc(boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- Matching e online respeitam a carteira sem mudar preferências salvas.
-- ---------------------------------------------------------------------------
create or replace function public.driver_accepts_payment_option(
  p_driver_id uuid,
  p_method text,
  p_timing text,
  p_channel text
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  with wallet_state as (
    select
      coalesce(pos.driver_wallet_enabled, false) as enabled,
      coalesce(w.status, 'normal') as status
    from public.platform_operation_settings pos
    left join public.driver_wallets w on w.driver_id = p_driver_id
    where pos.id = 1
  )
  select case
    when (select enabled from wallet_state) and (select status from wallet_state) = 'blocked'
      then false
    when (select enabled from wallet_state) and (select status from wallet_state) = 'recovery_only'
      then lower(trim(p_channel)) = 'online'
        and lower(trim(p_timing)) = 'prepaid'
        and lower(trim(p_method)) in ('pix','card')
        and exists (
          select 1 from public.driver_connect_accounts a
          where a.driver_id = p_driver_id
            and a.provider = 'stripe'
            and a.details_submitted
            and a.transfers_enabled
            and a.onboarding_status = 'enabled'
        )
    when lower(trim(p_channel)) = 'online'
      and lower(trim(p_timing)) = 'prepaid'
      and lower(trim(p_method)) in ('pix','card')
      then exists (
        select 1 from public.driver_connect_accounts a
        where a.driver_id = p_driver_id
          and a.provider = 'stripe'
          and a.details_submitted
          and a.transfers_enabled
          and a.onboarding_status = 'enabled'
      )
    when lower(trim(p_channel)) = 'physical'
      and lower(trim(p_timing)) = 'postpaid'
      and lower(trim(p_method)) in ('pix','card','cash')
      then exists (
        select 1 from public.driver_payment_capabilities c
        where c.driver_id = p_driver_id
          and c.method = lower(trim(p_method))
          and c.payment_timing = 'postpaid'
          and c.payment_channel = 'physical'
          and c.enabled
      )
    else false
  end;
$$;

revoke all on function public.driver_accepts_payment_option(uuid,text,text,text) from public;
grant execute on function public.driver_accepts_payment_option(uuid,text,text,text) to service_role;

create or replace function public.guard_wallet_before_offer_acceptance()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.ride_requests;
begin
  if new.status = 'accepted' and old.status is distinct from 'accepted' then
    select * into v_request from public.ride_requests where id = new.ride_request_id;
    if not public.driver_accepts_payment_option(
      new.driver_id,
      v_request.payment_method,
      v_request.payment_timing,
      v_request.payment_channel
    ) then
      raise exception 'A carteira do motorista não permite aceitar esta forma de pagamento.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists zz_trg_guard_wallet_before_offer_acceptance on public.ride_offers;
create trigger zz_trg_guard_wallet_before_offer_acceptance
before update of status on public.ride_offers
for each row execute function public.guard_wallet_before_offer_acceptance();

create or replace function public.set_driver_online_v2(p_status boolean)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_vehicle public.vehicles;
  v_wallet public.driver_wallets;
begin
  select * into v_driver from public.drivers where user_id = auth.uid();
  if v_driver.id is null then
    raise exception 'Cadastro de motorista não encontrado.';
  end if;

  if p_status then
    if v_driver.approval_status <> 'approved' then
      raise exception 'Seu cadastro ainda não foi aprovado.';
    end if;

    perform public.ensure_driver_wallet_internal(v_driver.id);
    v_wallet := public.refresh_driver_wallet_state_internal(v_driver.id);
    if v_wallet.status = 'blocked' then
      raise exception 'Seu saldo com a plataforma atingiu o limite. Regularize por Pix/boleto ou ative o modo de recuperação digital.';
    end if;

    select * into v_vehicle
      from public.vehicles
     where driver_id = v_driver.id
       and coalesce(status, 'pending') <> 'rejected'
     order by is_primary desc, created_at asc
     limit 1;

    if v_vehicle.id is null then
      raise exception 'Cadastre ao menos um veículo antes de ficar online.';
    end if;
  end if;

  update public.drivers
     set is_online = p_status,
         last_location_at = case when p_status then now() else last_location_at end,
         updated_at = now()
   where id = v_driver.id
   returning * into v_driver;

  return jsonb_build_object(
    'ok', true,
    'driver', to_jsonb(v_driver),
    'vehicle', case when v_vehicle.id is null then null else to_jsonb(v_vehicle) end,
    'wallet', case when v_wallet.id is null then null else to_jsonb(v_wallet) end
  );
end;
$$;

revoke all on function public.set_driver_online_v2(boolean) from public;
grant execute on function public.set_driver_online_v2(boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- Ganhos do motorista passam a devolver resumo da carteira.
-- ---------------------------------------------------------------------------
create or replace function public.get_driver_earnings_summary_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_today date := current_date;
  v_total numeric(12,2) := 0;
  v_platform numeric(12,2) := 0;
  v_rides integer := 0;
  v_recent jsonb;
  v_wallet jsonb;
begin
  select * into v_driver from public.drivers where user_id = v_user_id limit 1;
  if not found then raise exception 'Motorista não encontrado.'; end if;

  select
    coalesce(sum(driver_earning), 0)::numeric(12,2),
    coalesce(sum(platform_fee), 0)::numeric(12,2),
    count(*)::integer
  into v_total, v_platform, v_rides
  from public.rides r
  where r.driver_id = v_driver.id
    and r.status = 'completed'
    and (r.finished_at at time zone 'UTC')::date = v_today;

  select coalesce(jsonb_agg(to_jsonb(x) order by x.finished_at desc nulls last, x.created_at desc), '[]'::jsonb)
  into v_recent
  from (
    select * from public.rides r
    where r.driver_id = v_driver.id
    order by r.created_at desc limit 20
  ) x;

  v_wallet := public.get_my_driver_wallet_rpc();

  return jsonb_build_object(
    'today_total', v_total,
    'today_platform_fee', v_platform,
    'today_rides', v_rides,
    'rating', v_driver.rating,
    'total_trips', v_driver.total_trips,
    'recent_rides', coalesce(v_recent, '[]'::jsonb),
    'wallet', v_wallet
  );
end;
$$;

revoke all on function public.get_driver_earnings_summary_rpc() from public;
grant execute on function public.get_driver_earnings_summary_rpc() to authenticated;

-- ---------------------------------------------------------------------------
-- Administração e auditoria
-- Valor positivo concede crédito/reduz dívida; negativo aumenta a dívida.
-- ---------------------------------------------------------------------------
create or replace function public.admin_adjust_driver_wallet_rpc(
  p_driver_id uuid,
  p_amount numeric,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_reason text := nullif(trim(coalesce(p_reason, '')), '');
  v_result jsonb;
begin
  if not public.is_admin() then raise exception 'Apenas administradores.'; end if;
  if v_reason is null or length(v_reason) < 5 then
    raise exception 'Informe uma justificativa com pelo menos 5 caracteres.';
  end if;
  if coalesce(p_amount, 0) = 0 or abs(p_amount) > 100000 then
    raise exception 'Valor de ajuste inválido.';
  end if;

  v_result := public.post_driver_wallet_entry_internal(
    p_driver_id,
    round(p_amount, 2),
    'admin_adjustment',
    'admin-wallet-adjustment:' || gen_random_uuid()::text,
    v_reason,
    null,
    null,
    jsonb_build_object('reason', v_reason, 'admin_id', auth.uid()),
    auth.uid()
  );

  insert into public.admin_logs(admin_id, action, entity, entity_id, metadata)
  values (
    auth.uid(), 'driver_wallet_adjusted', 'driver_wallets', p_driver_id,
    jsonb_build_object('amount', round(p_amount, 2), 'reason', v_reason)
  );

  return v_result;
end;
$$;

revoke all on function public.admin_adjust_driver_wallet_rpc(uuid,numeric,text) from public;
grant execute on function public.admin_adjust_driver_wallet_rpc(uuid,numeric,text) to authenticated;

-- ---------------------------------------------------------------------------
-- Realtime e inicialização não retroativa.
-- A Etapa 10.45 começa a contabilizar novas confirmações após a migration.
-- ---------------------------------------------------------------------------
insert into public.driver_wallets(driver_id)
select d.id from public.drivers d
on conflict (driver_id) do nothing;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'driver_wallets'
    ) then alter publication supabase_realtime add table public.driver_wallets; end if;
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'driver_wallet_entries'
    ) then alter publication supabase_realtime add table public.driver_wallet_entries; end if;
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'driver_wallet_topups'
    ) then alter publication supabase_realtime add table public.driver_wallet_topups; end if;
  end if;
end $$;

comment on table public.driver_wallets is
  'Carteira interna da plataforma. Saldo negativo representa dívida do motorista; saldo positivo representa crédito interno.';
comment on table public.driver_wallet_entries is
  'Razão financeiro imutável e idempotente da carteira dos motoristas.';
comment on table public.driver_wallet_topups is
  'Regularizações de saldo por Pix ou boleto conciliadas pela Stripe.';

notify pgrst, 'reload schema';
