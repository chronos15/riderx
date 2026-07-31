-- Rider X - Etapa 10.20
-- Stripe como único gateway online + Stripe Connect para repasses aos motoristas.
-- Online: somente pré-pago (PIX/cartão/Google Pay/Apple Pay).
-- Pós-pago: somente físico (dinheiro, PIX físico ou cartão físico).

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Contas conectadas dos motoristas
-- ---------------------------------------------------------------------------
create table if not exists public.driver_connect_accounts (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null unique references public.drivers(id) on delete cascade,
  user_id uuid not null unique references public.profiles(id) on delete cascade,
  provider text not null default 'stripe' check (provider = 'stripe'),
  stripe_account_id text unique,
  country text not null default 'BR',
  account_type text not null default 'express',
  onboarding_status text not null default 'not_started'
    check (onboarding_status in ('not_started','pending','restricted','enabled','disabled')),
  details_submitted boolean not null default false,
  transfers_enabled boolean not null default false,
  payouts_enabled boolean not null default false,
  charges_enabled boolean not null default false,
  requirements_currently_due jsonb not null default '[]'::jsonb,
  requirements_past_due jsonb not null default '[]'::jsonb,
  requirements_eventually_due jsonb not null default '[]'::jsonb,
  disabled_reason text,
  payout_schedule text,
  last_synced_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_driver_connect_accounts_status
  on public.driver_connect_accounts(onboarding_status, transfers_enabled);

alter table public.driver_connect_accounts enable row level security;

drop policy if exists driver_connect_accounts_own_select on public.driver_connect_accounts;
create policy driver_connect_accounts_own_select
on public.driver_connect_accounts for select
to authenticated
using (user_id = auth.uid() or public.is_admin());

revoke insert, update, delete on public.driver_connect_accounts from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Transferências da plataforma para a conta conectada
-- ---------------------------------------------------------------------------
create table if not exists public.driver_transfers (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null unique references public.rides(id) on delete cascade,
  ride_request_id uuid references public.ride_requests(id) on delete set null,
  payment_transaction_id uuid not null references public.payment_transactions(id) on delete restrict,
  driver_id uuid not null references public.drivers(id) on delete restrict,
  connect_account_id uuid references public.driver_connect_accounts(id) on delete set null,
  stripe_account_id text,
  stripe_transfer_id text unique,
  transfer_group text not null,
  idempotency_key text not null unique,
  amount numeric(12,2) not null check (amount >= 0),
  currency text not null default 'BRL',
  status text not null default 'pending'
    check (status in ('pending','requires_onboarding','processing','transferred','failed','partially_reversed','reversed')),
  failure_code text,
  failure_message text,
  raw_response jsonb not null default '{}'::jsonb,
  transferred_at timestamptz,
  reversed_amount numeric(12,2) not null default 0,
  reversed_at timestamptz,
  retry_count integer not null default 0,
  last_attempt_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_driver_transfers_driver_created
  on public.driver_transfers(driver_id, created_at desc);
create index if not exists idx_driver_transfers_status_created
  on public.driver_transfers(status, created_at);

alter table public.driver_transfers enable row level security;

drop policy if exists driver_transfers_participants_select on public.driver_transfers;
create policy driver_transfers_participants_select
on public.driver_transfers for select
to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = driver_transfers.driver_id
      and d.user_id = auth.uid()
  )
);

revoke insert, update, delete on public.driver_transfers from anon, authenticated;

-- Informações Stripe adicionais da cobrança.
alter table public.payment_transactions
  add column if not exists stripe_charge_id text,
  add column if not exists stripe_customer_id text,
  add column if not exists transfer_group text,
  add column if not exists stripe_balance_transaction_id text;

create index if not exists idx_payment_transactions_transfer_group
  on public.payment_transactions(transfer_group)
  where transfer_group is not null;

-- ---------------------------------------------------------------------------
-- Desativa definitivamente Mercado Pago sem apagar histórico financeiro.
-- ---------------------------------------------------------------------------
update public.payment_transactions
set status = 'cancelled',
    status_detail = 'provider_removed_stripe_only',
    updated_at = now()
where provider = 'mercado_pago'
  and status in ('pending','in_process');

update public.payment_provider_customers
set provider = 'stripe',
    provider_customer_id = 'migration_required_' || user_id::text,
    updated_at = now()
where provider <> 'stripe';

-- Cartões do Mercado Pago não podem ser reaproveitados pela Stripe.
delete from public.payment_methods
where provider = 'mercado_pago'
   or (type = 'card' and provider <> 'stripe');

update public.payment_methods
set provider = case when type in ('pix','card') then 'stripe' else 'physical' end,
    label = case
      when type = 'pix' then 'Pix online'
      when type = 'card' then 'Cartão e carteiras digitais'
      else label
    end
where type in ('pix','card','cash');

alter table public.payment_transactions
  alter column provider set default 'stripe';

-- Encerra intenções antigas com combinações que deixam de existir. O histórico
-- concluído é preservado, mas nenhuma solicitação ativa pode continuar como
-- pós-paga online ou pré-paga física depois desta migration.
update public.ride_requests
set status = 'cancelled',
    cancelled_at = coalesce(cancelled_at, now()),
    payment_error = 'Forma de pagamento descontinuada na Etapa 10.20.',
    updated_at = now()
where status in ('awaiting_payment','searching','accepted','driver_arriving')
  and not (
    (payment_channel = 'online' and payment_timing = 'prepaid' and payment_method in ('pix','card'))
    or
    (payment_channel = 'physical' and payment_timing = 'postpaid' and payment_method in ('pix','card','cash'))
  );

update public.ride_offers ro
set status = 'expired',
    responded_at = coalesce(ro.responded_at, now())
from public.ride_requests rr
where rr.id = ro.ride_request_id
  and rr.status = 'cancelled'
  and ro.status = 'pending';

-- ---------------------------------------------------------------------------
-- Carteira do cliente: métodos são preferências. Cartões salvos são geridos
-- dentro do PaymentSheet da Stripe e nunca persistidos localmente.
-- ---------------------------------------------------------------------------
drop index if exists public.uq_payment_methods_builtin_type;
create unique index if not exists uq_payment_methods_builtin_type
  on public.payment_methods(user_id, type)
  where type in ('pix','card','cash');

create or replace function public.upsert_payment_method_rpc(
  p_type text,
  p_label text,
  p_is_default boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_method public.payment_methods;
  v_type text := lower(trim(coalesce(p_type, 'cash')));
  v_make_default boolean;
begin
  if v_user_id is null then raise exception 'Usuario nao autenticado.'; end if;
  if v_type not in ('cash','pix','card') then
    raise exception 'Forma de pagamento invalida.';
  end if;

  select coalesce(p_is_default, false) or not exists (
    select 1 from public.payment_methods where user_id = v_user_id and is_default
  ) into v_make_default;

  if v_make_default then
    update public.payment_methods set is_default = false where user_id = v_user_id;
  end if;

  insert into public.payment_methods as existing(
    user_id, type, label, is_default, provider, metadata
  ) values (
    v_user_id,
    v_type,
    coalesce(nullif(trim(p_label), ''), case
      when v_type = 'pix' then 'Pix online'
      when v_type = 'card' then 'Cartao e carteiras digitais'
      else 'Dinheiro'
    end),
    v_make_default,
    case when v_type in ('pix','card') then 'stripe' else 'physical' end,
    '{}'::jsonb
  )
  on conflict (user_id, type) where type in ('pix','card','cash')
  do update set
    label = excluded.label,
    provider = excluded.provider,
    is_default = case when excluded.is_default then true else existing.is_default end
  returning * into v_method;

  return jsonb_build_object('payment_method', to_jsonb(v_method) - 'external_id');
end;
$$;

revoke all on function public.upsert_payment_method_rpc(text,text,boolean) from public;
grant execute on function public.upsert_payment_method_rpc(text,text,boolean) to authenticated;

create or replace function public.list_my_payment_methods_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_items jsonb;
begin
  if v_user_id is null then raise exception 'Usuario nao autenticado.'; end if;
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', pm.id,
      'type', pm.type,
      'label', pm.label,
      'is_default', pm.is_default,
      'provider', pm.provider
    ) order by pm.is_default desc, pm.created_at desc
  ), '[]'::jsonb)
  into v_items
  from public.payment_methods pm
  where pm.user_id = v_user_id
    and pm.type in ('pix','card','cash');
  return jsonb_build_object('items', v_items);
end;
$$;

revoke all on function public.list_my_payment_methods_rpc() from public;
grant execute on function public.list_my_payment_methods_rpc() to authenticated;

-- ---------------------------------------------------------------------------
-- Regras definitivas das combinações de pagamento.
-- ---------------------------------------------------------------------------
create or replace function public.validate_ride_payment_option()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.payment_method := lower(trim(new.payment_method));
  new.payment_timing := lower(trim(new.payment_timing));
  new.payment_channel := lower(trim(new.payment_channel));

  if new.payment_method not in ('pix','card','cash') then
    raise exception 'Forma de pagamento invalida.';
  end if;

  if new.payment_channel = 'online' then
    if new.payment_timing <> 'prepaid' or new.payment_method not in ('pix','card') then
      raise exception 'Pagamento online e permitido apenas como pre-pagamento por Pix ou cartao.';
    end if;
  elsif new.payment_channel = 'physical' then
    if new.payment_timing <> 'postpaid' or new.payment_method not in ('pix','card','cash') then
      raise exception 'Pagamento fisico e permitido apenas apos a corrida.';
    end if;
  else
    raise exception 'Canal de pagamento invalido.';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_reject_postpaid_online_request on public.ride_requests;
drop trigger if exists trg_reject_postpaid_online_ride on public.rides;
drop trigger if exists trg_validate_ride_payment_request on public.ride_requests;
drop trigger if exists trg_validate_ride_payment_ride on public.rides;
create trigger trg_validate_ride_payment_request
before insert or update of payment_method,payment_timing,payment_channel on public.ride_requests
for each row execute function public.validate_ride_payment_option();
create trigger trg_validate_ride_payment_ride
before insert or update of payment_method,payment_timing,payment_channel on public.rides
for each row execute function public.validate_ride_payment_option();

-- Apenas opções físicas pós-pagas são configuradas pelo motorista.
update public.driver_payment_capabilities
set enabled = false, updated_at = now()
where payment_channel <> 'physical'
   or payment_timing <> 'postpaid';

create or replace function public.reject_invalid_driver_capability()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.enabled and (
    new.payment_channel <> 'physical'
    or new.payment_timing <> 'postpaid'
    or new.method not in ('pix','card','cash')
  ) then
    raise exception 'O motorista configura apenas pagamentos fisicos pos-pagos.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_reject_postpaid_online_driver_capability on public.driver_payment_capabilities;
drop trigger if exists trg_reject_invalid_driver_capability on public.driver_payment_capabilities;
create trigger trg_reject_invalid_driver_capability
before insert or update on public.driver_payment_capabilities
for each row execute function public.reject_invalid_driver_capability();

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
  select case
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

create or replace function public.get_driver_payment_capabilities_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_settings public.driver_payment_settings;
  v_connect public.driver_connect_accounts;
  v_items jsonb;
begin
  select * into v_driver from public.drivers where user_id = auth.uid() limit 1;
  if not found then raise exception 'Cadastro de motorista nao encontrado.'; end if;

  insert into public.driver_payment_settings(driver_id) values (v_driver.id)
  on conflict (driver_id) do nothing;
  select * into v_settings from public.driver_payment_settings where driver_id = v_driver.id;
  select * into v_connect from public.driver_connect_accounts where driver_id = v_driver.id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'method', option.method,
    'payment_timing', 'postpaid',
    'payment_channel', 'physical',
    'enabled', coalesce(c.enabled, false)
  ) order by option.sort_order), '[]'::jsonb)
  into v_items
  from (values ('pix',1),('card',2),('cash',3)) as option(method,sort_order)
  left join public.driver_payment_capabilities c
    on c.driver_id = v_driver.id
   and c.method = option.method
   and c.payment_timing = 'postpaid'
   and c.payment_channel = 'physical';

  return jsonb_build_object(
    'items', v_items,
    'physical_pix_key', v_settings.physical_pix_key,
    'card_machine_label', v_settings.card_machine_label,
    'stripe_connect', case when v_connect.id is null then jsonb_build_object(
      'status','not_started','transfers_enabled',false,'payouts_enabled',false
    ) else jsonb_build_object(
      'status',v_connect.onboarding_status,
      'details_submitted',v_connect.details_submitted,
      'transfers_enabled',v_connect.transfers_enabled,
      'payouts_enabled',v_connect.payouts_enabled,
      'disabled_reason',v_connect.disabled_reason
    ) end
  );
end;
$$;

revoke all on function public.get_driver_payment_capabilities_rpc() from public;
grant execute on function public.get_driver_payment_capabilities_rpc() to authenticated;

create or replace function public.save_driver_payment_capabilities_rpc(
  p_capabilities jsonb,
  p_physical_pix_key text default null,
  p_card_machine_label text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_item jsonb;
  v_method text;
  v_enabled boolean;
  v_pix_key text := nullif(trim(coalesce(p_physical_pix_key,'')), '');
  v_card_label text := nullif(trim(coalesce(p_card_machine_label,'')), '');
  v_pix_enabled boolean := false;
  v_card_enabled boolean := false;
begin
  select * into v_driver from public.drivers where user_id = auth.uid() for update;
  if not found then raise exception 'Cadastro de motorista nao encontrado.'; end if;
  if jsonb_typeof(coalesce(p_capabilities,'[]'::jsonb)) <> 'array' then
    raise exception 'Lista de pagamentos invalida.';
  end if;

  update public.driver_payment_capabilities
  set enabled = false, updated_at = now()
  where driver_id = v_driver.id;

  for v_item in select value from jsonb_array_elements(p_capabilities)
  loop
    v_method := lower(trim(coalesce(v_item ->> 'method','')));
    v_enabled := coalesce((v_item ->> 'enabled')::boolean, false);
    if v_method not in ('pix','card','cash') then
      raise exception 'Forma de pagamento fisico invalida.';
    end if;
    insert into public.driver_payment_capabilities(
      driver_id,method,payment_timing,payment_channel,enabled
    ) values (
      v_driver.id,v_method,'postpaid','physical',v_enabled
    )
    on conflict (driver_id,method,payment_timing,payment_channel)
    do update set enabled = excluded.enabled, updated_at = now();
    if v_method = 'pix' and v_enabled then v_pix_enabled := true; end if;
    if v_method = 'card' and v_enabled then v_card_enabled := true; end if;
  end loop;

  if v_pix_enabled and v_pix_key is null then
    raise exception 'Informe a chave PIX usada no recebimento fisico.';
  end if;
  if v_card_enabled and v_card_label is null then
    raise exception 'Informe como identificar sua maquininha.';
  end if;

  insert into public.driver_payment_settings(driver_id,physical_pix_key,card_machine_label)
  values (v_driver.id,v_pix_key,v_card_label)
  on conflict (driver_id) do update set
    physical_pix_key = excluded.physical_pix_key,
    card_machine_label = excluded.card_machine_label,
    updated_at = now();

  return public.get_driver_payment_capabilities_rpc();
end;
$$;

revoke all on function public.save_driver_payment_capabilities_rpc(jsonb,text,text) from public;
grant execute on function public.save_driver_payment_capabilities_rpc(jsonb,text,text) to authenticated;

-- Resumo de repasses para o app Motorista.
create or replace function public.get_my_driver_transfers_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver_id uuid;
  v_items jsonb;
  v_pending numeric;
  v_transferred numeric;
begin
  select id into v_driver_id from public.drivers where user_id = auth.uid() limit 1;
  if v_driver_id is null then raise exception 'Motorista nao encontrado.'; end if;

  select
    coalesce(sum(amount - reversed_amount) filter (where status in ('pending','requires_onboarding','processing')),0),
    coalesce(sum(amount - reversed_amount) filter (where status in ('transferred','partially_reversed')),0)
  into v_pending,v_transferred
  from public.driver_transfers where driver_id = v_driver_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',t.id,
    'ride_id',t.ride_id,
    'amount',t.amount,
    'reversed_amount',t.reversed_amount,
    'status',t.status,
    'failure_message',t.failure_message,
    'transferred_at',t.transferred_at,
    'created_at',t.created_at
  ) order by t.created_at desc), '[]'::jsonb)
  into v_items
  from (select * from public.driver_transfers where driver_id = v_driver_id order by created_at desc limit 50) t;

  return jsonb_build_object(
    'pending_amount',v_pending,
    'transferred_amount',v_transferred,
    'items',v_items
  );
end;
$$;

revoke all on function public.get_my_driver_transfers_rpc() from public;
grant execute on function public.get_my_driver_transfers_rpc() to authenticated;

-- Realtime para status do onboarding e repasses.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'driver_connect_accounts'
    ) then alter publication supabase_realtime add table public.driver_connect_accounts; end if;
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'driver_transfers'
    ) then alter publication supabase_realtime add table public.driver_transfers; end if;
  end if;
end $$;

notify pgrst, 'reload schema';
