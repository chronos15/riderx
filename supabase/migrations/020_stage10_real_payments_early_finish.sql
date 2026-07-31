-- Rider X - Etapa 10
-- Pagamentos reais via gateway, conciliação, estorno e finalização auditada.

create extension if not exists pgcrypto;
create extension if not exists postgis;

alter table public.rides
  add column if not exists finish_lat double precision,
  add column if not exists finish_lng double precision,
  add column if not exists distance_to_destination_m numeric(10,2),
  add column if not exists early_finish boolean not null default false,
  add column if not exists finish_reason_code text,
  add column if not exists finish_reason_text text,
  add column if not exists finish_requested_at timestamptz,
  add column if not exists payment_error text,
  add column if not exists refunded_at timestamptz;

create table if not exists public.payment_transactions (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete restrict,
  provider text not null default 'mercado_pago',
  method text not null check (method in ('pix', 'card', 'cash')),
  status text not null default 'pending'
    check (status in (
      'pending', 'in_process', 'approved', 'rejected', 'cancelled',
      'refunded', 'charged_back', 'expired', 'failed'
    )),
  amount numeric(12,2) not null check (amount > 0),
  currency text not null default 'BRL',
  external_reference text not null unique,
  idempotency_key text not null unique,
  provider_preference_id text,
  provider_payment_id text,
  checkout_url text,
  status_detail text,
  raw_response jsonb not null default '{}'::jsonb,
  paid_at timestamptz,
  refunded_at timestamptz,
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists uq_payment_provider_payment
  on public.payment_transactions(provider, provider_payment_id)
  where provider_payment_id is not null;
create index if not exists idx_payment_transactions_ride_created
  on public.payment_transactions(ride_id, created_at desc);
create index if not exists idx_payment_transactions_status_created
  on public.payment_transactions(status, created_at desc);

create table if not exists public.payment_webhook_events (
  id uuid primary key default gen_random_uuid(),
  provider text not null,
  provider_event_id text,
  provider_payment_id text,
  event_type text,
  signature_valid boolean not null default false,
  payload jsonb not null default '{}'::jsonb,
  processed_at timestamptz,
  processing_error text,
  created_at timestamptz not null default now()
);

create unique index if not exists uq_payment_webhook_provider_event
  on public.payment_webhook_events(provider, provider_event_id)
  where provider_event_id is not null;

alter table public.payment_transactions enable row level security;
alter table public.payment_webhook_events enable row level security;

drop policy if exists payment_transactions_participants_select on public.payment_transactions;
create policy payment_transactions_participants_select
on public.payment_transactions for select
to authenticated
using (
  user_id = auth.uid()
  or public.is_admin()
  or exists (
    select 1
    from public.rides r
    join public.drivers d on d.id = r.driver_id
    where r.id = payment_transactions.ride_id
      and d.user_id = auth.uid()
  )
);

drop policy if exists payment_transactions_no_direct_insert on public.payment_transactions;
create policy payment_transactions_no_direct_insert
on public.payment_transactions for insert
to authenticated
with check (false);

drop policy if exists payment_transactions_no_direct_update on public.payment_transactions;
create policy payment_transactions_no_direct_update
on public.payment_transactions for update
to authenticated
using (false)
with check (false);

drop policy if exists payment_webhook_events_admin_select on public.payment_webhook_events;
create policy payment_webhook_events_admin_select
on public.payment_webhook_events for select
to authenticated
using (public.is_admin());

-- A versão anterior marcava pagamentos online como pagos ao concluir a viagem.
-- A Etapa 10 separa conclusão operacional de confirmação financeira.
drop function if exists public.confirm_simulated_payment_rpc(uuid, text);
drop function if exists public.finish_ride_rpc(uuid, numeric, integer);

create or replace function public.finish_ride_rpc(
  p_ride_id uuid,
  p_distance_km numeric default null,
  p_duration_min integer default null,
  p_finish_lat double precision default null,
  p_finish_lng double precision default null,
  p_finish_reason_code text default null,
  p_finish_reason_text text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_ride public.rides;
  v_tracked_distance numeric(10,2);
  v_distance numeric(10,2);
  v_duration integer;
  v_snapshot jsonb;
  v_base_fare numeric(12,2);
  v_price_per_km numeric(12,2);
  v_price_per_minute numeric(12,2);
  v_minimum_fare numeric(12,2);
  v_rate_multiplier numeric(10,4);
  v_minimum_multiplier numeric(10,4);
  v_region_multiplier numeric(10,4);
  v_platform_fee_percent numeric(5,2);
  v_price numeric(12,2);
  v_fee numeric(12,2);
  v_earning numeric(12,2);
  v_finish_lat double precision;
  v_finish_lng double precision;
  v_destination_distance_m numeric(10,2);
  v_reason_code text := lower(trim(coalesce(p_finish_reason_code, '')));
  v_reason_text text := nullif(trim(coalesce(p_finish_reason_text, '')), '');
begin
  if v_user_id is null then raise exception 'Usuário não autenticado.'; end if;

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  limit 1;
  if not found then raise exception 'Motorista não encontrado.'; end if;

  select * into v_ride
  from public.rides
  where id = p_ride_id
  for update;

  if not found or v_ride.driver_id <> v_driver.id then
    raise exception 'Corrida inválida.';
  end if;
  if v_ride.status <> 'in_progress' then
    raise exception 'A corrida não está em andamento.';
  end if;

  v_finish_lat := coalesce(p_finish_lat, v_driver.current_lat);
  v_finish_lng := coalesce(p_finish_lng, v_driver.current_lng);
  if v_finish_lat is null or v_finish_lng is null then
    raise exception 'Não foi possível validar sua localização. Atualize o GPS e tente novamente.';
  end if;
  if v_finish_lat not between -90 and 90 or v_finish_lng not between -180 and 180 then
    raise exception 'Localização de finalização inválida.';
  end if;
  if v_ride.destination_lat is null or v_ride.destination_lng is null then
    raise exception 'O destino da corrida não possui coordenadas válidas.';
  end if;

  if v_reason_code not in ('client_requested', 'other') then
    raise exception 'Confirme o motivo da finalização: cliente solicitou ou outros.';
  end if;
  if v_reason_code = 'other' and v_reason_text is null then
    raise exception 'Descreva o motivo da finalização.';
  end if;

  v_destination_distance_m := round(st_distance(
    st_setsrid(st_makepoint(v_finish_lng, v_finish_lat), 4326)::geography,
    st_setsrid(st_makepoint(v_ride.destination_lng, v_ride.destination_lat), 4326)::geography
  )::numeric, 2);

  select round((coalesce(sum(st_distance(location, previous_location)), 0) / 1000)::numeric, 2)
  into v_tracked_distance
  from (
    select location, lag(location) over (order by created_at, id) as previous_location
    from public.ride_locations
    where ride_id = p_ride_id
      and created_at >= coalesce(v_ride.started_at, v_ride.created_at)
  ) positions
  where previous_location is not null;

  v_distance := greatest(.10, coalesce(nullif(v_tracked_distance, 0), p_distance_km, v_ride.distance_km, .10));
  v_duration := greatest(1, coalesce(
    case
      when v_ride.started_at is not null
      then ceil(extract(epoch from (now() - v_ride.started_at)) / 60)::integer
      else null
    end,
    p_duration_min,
    v_ride.duration_min,
    1
  ));

  v_snapshot := v_ride.fare_snapshot;
  if v_snapshot is null then
    v_snapshot := public.calculate_category_fare(
      v_ride.vehicle_category,
      v_distance,
      v_duration,
      v_ride.pickup_lat,
      v_ride.pickup_lng,
      null
    );
  end if;

  v_base_fare := coalesce(nullif(v_snapshot ->> 'base_fare', '')::numeric, 0);
  v_price_per_km := coalesce(nullif(v_snapshot ->> 'price_per_km', '')::numeric, 0);
  v_price_per_minute := coalesce(nullif(v_snapshot ->> 'price_per_minute', '')::numeric, 0);
  v_minimum_fare := coalesce(
    nullif(v_snapshot ->> 'configured_minimum_fare', '')::numeric,
    nullif(v_snapshot ->> 'minimum_fare', '')::numeric,
    0
  );
  v_rate_multiplier := greatest(.01, coalesce(nullif(v_snapshot ->> 'rate_multiplier', '')::numeric, 1));
  v_minimum_multiplier := greatest(.01, coalesce(nullif(v_snapshot ->> 'minimum_multiplier', '')::numeric, 1));
  v_region_multiplier := greatest(.01, coalesce(nullif(v_snapshot ->> 'region_multiplier', '')::numeric, 1));
  v_platform_fee_percent := greatest(0, coalesce(nullif(v_snapshot ->> 'platform_fee_percent', '')::numeric, 15));

  v_price := round((greatest(
    v_minimum_fare * v_minimum_multiplier,
    (v_base_fare + v_distance * v_price_per_km + v_duration * v_price_per_minute) * v_rate_multiplier
  ) * v_region_multiplier)::numeric, 2);
  v_fee := round((v_price * v_platform_fee_percent / 100)::numeric, 2);
  v_earning := greatest(0, v_price - v_fee);

  update public.rides
     set status = 'completed',
         finished_at = now(),
         actual_distance_km = v_distance,
         actual_duration_min = v_duration,
         distance_km = v_distance,
         duration_min = v_duration,
         final_price = v_price,
         platform_fee = v_fee,
         driver_earning = v_earning,
         fare_snapshot = v_snapshot,
         finish_lat = v_finish_lat,
         finish_lng = v_finish_lng,
         distance_to_destination_m = v_destination_distance_m,
         early_finish = v_destination_distance_m > 50,
         finish_reason_code = v_reason_code,
         finish_reason_text = v_reason_text,
         finish_requested_at = now(),
         payment_status = case
           when payment_method = 'cash' then 'pending_cash'
           else 'pending'
         end,
         payment_provider = case
           when payment_method = 'cash' then 'cash'
           else 'mercado_pago'
         end,
         payment_reference = null,
         paid_at = null,
         payment_error = null,
         last_status_at = now(),
         state_version = state_version + 1,
         updated_at = now()
   where id = p_ride_id
   returning * into v_ride;

  update public.ride_requests
     set status = 'completed',
         completed_at = now(),
         state_version = state_version + 1,
         updated_at = now()
   where id = v_ride.ride_request_id;

  update public.drivers
     set is_online = true,
         total_trips = coalesce(total_trips, 0) + 1,
         updated_at = now()
   where id = v_driver.id;

  insert into public.ride_status_events (
    ride_id, ride_request_id, actor_user_id, actor_role,
    previous_status, new_status, metadata
  ) values (
    v_ride.id, v_ride.ride_request_id, v_user_id, 'driver',
    'in_progress', 'finish_audit',
    jsonb_build_object(
      'finish_lat', v_finish_lat,
      'finish_lng', v_finish_lng,
      'distance_to_destination_m', v_destination_distance_m,
      'early_finish', v_destination_distance_m > 50,
      'reason_code', v_reason_code,
      'reason_text', v_reason_text
    )
  );

  return jsonb_build_object(
    'ride', to_jsonb(v_ride) - 'boarding_code',
    'finish_audit', jsonb_build_object(
      'distance_to_destination_m', v_destination_distance_m,
      'early_finish', v_destination_distance_m > 50,
      'reason_code', v_reason_code
    )
  );
end;
$$;

revoke all on function public.finish_ride_rpc(
  uuid, numeric, integer, double precision, double precision, text, text
) from public;
grant execute on function public.finish_ride_rpc(
  uuid, numeric, integer, double precision, double precision, text, text
) to authenticated;

create or replace function public.get_ride_payment_rpc(p_ride_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver_id uuid;
  v_ride public.rides;
  v_transaction public.payment_transactions;
begin
  if v_user_id is null then raise exception 'Usuário não autenticado.'; end if;
  select id into v_driver_id from public.drivers where user_id = v_user_id limit 1;
  select * into v_ride from public.rides where id = p_ride_id;
  if not found then raise exception 'Corrida não encontrada.'; end if;
  if not (public.is_admin() or v_ride.client_id = v_user_id or v_ride.driver_id = v_driver_id) then
    raise exception 'Sem permissão para consultar este pagamento.';
  end if;

  select * into v_transaction
  from public.payment_transactions
  where ride_id = p_ride_id
  order by created_at desc
  limit 1;

  return jsonb_build_object(
    'ride', jsonb_build_object(
      'id', v_ride.id,
      'payment_method', v_ride.payment_method,
      'payment_status', v_ride.payment_status,
      'payment_provider', v_ride.payment_provider,
      'payment_reference', v_ride.payment_reference,
      'final_price', v_ride.final_price,
      'paid_at', v_ride.paid_at,
      'refunded_at', v_ride.refunded_at,
      'payment_error', v_ride.payment_error
    ),
    'transaction', case
      when v_transaction.id is null then null
      else to_jsonb(v_transaction) - 'raw_response'
    end
  );
end;
$$;

create or replace function public.confirm_cash_payment_rpc(p_ride_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_ride public.rides;
  v_transaction public.payment_transactions;
begin
  select * into v_driver from public.drivers where user_id = v_user_id limit 1;
  if not found then raise exception 'Motorista não encontrado.'; end if;

  select * into v_ride from public.rides where id = p_ride_id for update;
  if not found or v_ride.driver_id <> v_driver.id then raise exception 'Corrida inválida.'; end if;
  if v_ride.status <> 'completed' then raise exception 'Finalize a corrida antes de confirmar o dinheiro.'; end if;
  if v_ride.payment_method <> 'cash' then raise exception 'Esta corrida não foi escolhida para pagamento em dinheiro.'; end if;

  if v_ride.payment_status = 'paid' then
    return jsonb_build_object('ride', to_jsonb(v_ride));
  end if;

  insert into public.payment_transactions (
    ride_id, user_id, provider, method, status, amount,
    external_reference, idempotency_key, provider_payment_id,
    status_detail, paid_at
  ) values (
    v_ride.id, v_ride.client_id, 'cash', 'cash', 'approved', v_ride.final_price,
    'cash-' || v_ride.id::text,
    'cash-' || v_ride.id::text,
    'cash-' || v_ride.id::text,
    'Confirmado pelo motorista', now()
  )
  on conflict (external_reference) do update
    set status = 'approved',
        status_detail = 'Confirmado pelo motorista',
        paid_at = coalesce(public.payment_transactions.paid_at, now()),
        updated_at = now()
  returning * into v_transaction;

  update public.rides
     set payment_status = 'paid',
         payment_provider = 'cash',
         payment_reference = v_transaction.provider_payment_id,
         paid_at = coalesce(paid_at, now()),
         payment_error = null,
         updated_at = now()
   where id = v_ride.id
   returning * into v_ride;

  return jsonb_build_object('ride', to_jsonb(v_ride), 'transaction', to_jsonb(v_transaction) - 'raw_response');
end;
$$;

grant execute on function public.get_ride_payment_rpc(uuid) to authenticated;
grant execute on function public.confirm_cash_payment_rpc(uuid) to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = 'payment_transactions'
    ) then
      alter publication supabase_realtime add table public.payment_transactions;
    end if;
  end if;
end $$;
