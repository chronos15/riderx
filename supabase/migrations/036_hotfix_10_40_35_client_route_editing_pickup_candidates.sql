-- RiderX Hotfix 10.40.35
-- Ponto de embarque sugerido e alteração transacional de origem/destino.

create extension if not exists pgcrypto;
create extension if not exists postgis;

alter table public.ride_requests
  add column if not exists route_revision integer not null default 0,
  add column if not exists last_route_change_at timestamptz;

alter table public.rides
  add column if not exists route_revision integer not null default 0,
  add column if not exists last_route_change_at timestamptz;

create table if not exists public.ride_route_changes (
  id uuid primary key default gen_random_uuid(),
  ride_request_id uuid not null references public.ride_requests(id) on delete cascade,
  ride_id uuid references public.rides(id) on delete cascade,
  client_id uuid not null references public.profiles(id) on delete restrict,
  change_type text not null check (change_type in ('pickup','destination','both')),
  status text not null default 'created' check (status in (
    'created','awaiting_payment','payment_processing','refund_processing',
    'applying','applied','cancelled','failed'
  )),
  previous_status text not null,
  old_pickup_address text,
  old_pickup_lat double precision,
  old_pickup_lng double precision,
  new_pickup_address text,
  new_pickup_lat double precision,
  new_pickup_lng double precision,
  old_destination_address text,
  old_destination_lat double precision,
  old_destination_lng double precision,
  new_destination_address text,
  new_destination_lat double precision,
  new_destination_lng double precision,
  old_distance_km numeric(10,3),
  old_duration_min integer,
  new_distance_km numeric(10,3) not null,
  new_duration_min integer not null,
  old_price numeric(12,2) not null,
  new_price numeric(12,2) not null,
  price_delta numeric(12,2) not null,
  additional_charge_amount numeric(12,2) not null default 0,
  refund_amount numeric(12,2) not null default 0,
  payment_method text,
  payment_timing text,
  payment_channel text,
  payment_transaction_id uuid references public.payment_transactions(id) on delete set null,
  provider_refund_ids jsonb not null default '[]'::jsonb,
  route_geometry jsonb not null default '[]'::jsonb,
  fare_snapshot jsonb not null default '{}'::jsonb,
  failure_reason text,
  applied_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_ride_route_changes_request_created
  on public.ride_route_changes(ride_request_id, created_at desc);
create index if not exists idx_ride_route_changes_ride_created
  on public.ride_route_changes(ride_id, created_at desc)
  where ride_id is not null;
create unique index if not exists uq_pending_route_change_per_request
  on public.ride_route_changes(ride_request_id)
  where status in ('created','awaiting_payment','payment_processing','refund_processing','applying');

alter table public.payment_transactions
  add column if not exists route_change_id uuid references public.ride_route_changes(id) on delete set null;

alter table public.payment_transactions
  drop constraint if exists payment_transactions_payment_purpose_check;
alter table public.payment_transactions
  add constraint payment_transactions_payment_purpose_check
  check (payment_purpose in ('ride_fare','cancellation_fee','route_adjustment'));

create index if not exists idx_payment_transactions_route_change
  on public.payment_transactions(route_change_id, created_at desc)
  where route_change_id is not null;

alter table public.ride_route_changes enable row level security;

-- Impede finalizar a viagem enquanto uma alteração financeira/de rota está em
-- processamento. O trigger roda na mesma transação do finish_ride_rpc e fecha
-- a janela de corrida entre estorno/cobrança e aplicação da nova rota.
create or replace function public.block_ride_finish_during_route_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status = 'completed'
     and old.status is distinct from 'completed'
     and exists (
       select 1
         from public.ride_route_changes c
        where c.ride_request_id = new.ride_request_id
          and c.status in (
            'created','awaiting_payment','payment_processing',
            'refund_processing','applying'
          )
     ) then
    raise exception 'Existe uma alteração de rota em processamento. Aguarde a confirmação antes de finalizar.';
  end if;
  return new;
end;
$$;

drop trigger if exists zzy_block_ride_finish_during_route_change on public.rides;
create trigger zzy_block_ride_finish_during_route_change
before update of status on public.rides
for each row execute function public.block_ride_finish_during_route_change();

drop policy if exists ride_route_changes_participants_select on public.ride_route_changes;
create policy ride_route_changes_participants_select
on public.ride_route_changes for select to authenticated
using (
  client_id = auth.uid()
  or public.is_admin()
  or exists (
    select 1
      from public.rides r
      join public.drivers d on d.id = r.driver_id
     where r.id = ride_route_changes.ride_id
       and d.user_id = auth.uid()
  )
);

drop policy if exists ride_route_changes_no_direct_insert on public.ride_route_changes;
create policy ride_route_changes_no_direct_insert
on public.ride_route_changes for insert to authenticated with check (false);
drop policy if exists ride_route_changes_no_direct_update on public.ride_route_changes;
create policy ride_route_changes_no_direct_update
on public.ride_route_changes for update to authenticated using (false) with check (false);
drop policy if exists ride_route_changes_no_direct_delete on public.ride_route_changes;
create policy ride_route_changes_no_direct_delete
on public.ride_route_changes for delete to authenticated using (false);

create or replace function public.apply_ride_route_change_rpc(
  p_route_change_id uuid,
  p_client_id uuid,
  p_transaction_id uuid default null,
  p_provider_refund_ids jsonb default '[]'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_change public.ride_route_changes;
  v_request public.ride_requests;
  v_ride public.rides;
  v_now timestamptz := now();
  v_offers integer := 0;
begin
  select * into v_change
    from public.ride_route_changes
   where id = p_route_change_id
   for update;
  if not found or v_change.client_id <> p_client_id then
    raise exception 'Alteração de rota não encontrada.';
  end if;
  if v_change.status = 'applied' then
    select * into v_request from public.ride_requests where id = v_change.ride_request_id;
    select * into v_ride from public.rides where id = v_change.ride_id;
    return jsonb_build_object(
      'route_change', to_jsonb(v_change),
      'ride_request', to_jsonb(v_request),
      'ride', case when v_ride.id is null then null else to_jsonb(v_ride) end,
      'duplicate', true
    );
  end if;
  if v_change.status not in ('created','payment_processing','refund_processing','applying','awaiting_payment','cancelled') then
    raise exception 'Esta alteração de rota não pode mais ser aplicada.';
  end if;
  if v_change.status = 'cancelled' and v_change.additional_charge_amount <= 0 then
    raise exception 'Esta alteração de rota foi cancelada.';
  end if;
  if v_change.additional_charge_amount > 0 then
    if p_transaction_id is null or not exists (
      select 1 from public.payment_transactions pt
       where pt.id = p_transaction_id
         and pt.route_change_id = v_change.id
         and pt.status = 'approved'
         and pt.payment_purpose = 'route_adjustment'
    ) then
      raise exception 'A cobrança adicional ainda não foi confirmada.';
    end if;
  end if;

  select * into v_request
    from public.ride_requests
   where id = v_change.ride_request_id
   for update;
  if not found or v_request.client_id <> p_client_id then
    raise exception 'Solicitação de corrida inválida.';
  end if;
  if v_request.status not in (
    'awaiting_payment','searching','queued','accepted','driver_arriving',
    'driver_arrived','in_progress'
  ) then
    raise exception 'A corrida não aceita mais alteração de rota.';
  end if;

  select * into v_ride
    from public.rides
   where id = v_change.ride_id
   for update;

  if v_change.change_type in ('pickup','both') then
    if v_request.status = 'in_progress'
       or (v_ride.id is not null and v_ride.boarding_confirmed_at is not null) then
      raise exception 'A origem não pode ser alterada após o embarque.';
    end if;
  end if;

  update public.ride_requests
     set pickup_address = v_change.new_pickup_address,
         pickup_lat = v_change.new_pickup_lat,
         pickup_lng = v_change.new_pickup_lng,
         pickup_location = st_setsrid(
           st_makepoint(v_change.new_pickup_lng, v_change.new_pickup_lat), 4326
         )::geography,
         destination_address = v_change.new_destination_address,
         destination_lat = v_change.new_destination_lat,
         destination_lng = v_change.new_destination_lng,
         destination_location = st_setsrid(
           st_makepoint(v_change.new_destination_lng, v_change.new_destination_lat), 4326
         )::geography,
         estimated_distance_km = v_change.new_distance_km,
         estimated_duration_min = v_change.new_duration_min,
         estimated_price = v_change.new_price,
         fare_snapshot = case
           when v_change.fare_snapshot = '{}'::jsonb then fare_snapshot
           else v_change.fare_snapshot
         end,
         route_revision = route_revision + 1,
         last_route_change_at = v_now,
         state_version = state_version + 1,
         updated_at = v_now
   where id = v_request.id
   returning * into v_request;

  if v_ride.id is not null then
    update public.rides
       set pickup_address = v_change.new_pickup_address,
           pickup_lat = v_change.new_pickup_lat,
           pickup_lng = v_change.new_pickup_lng,
           destination_address = v_change.new_destination_address,
           destination_lat = v_change.new_destination_lat,
           destination_lng = v_change.new_destination_lng,
           distance_km = v_change.new_distance_km,
           duration_min = v_change.new_duration_min,
           final_price = v_change.new_price,
           fare_snapshot = case
             when v_change.fare_snapshot = '{}'::jsonb then fare_snapshot
             else v_change.fare_snapshot
           end,
           route_revision = route_revision + 1,
           last_route_change_at = v_now,
           state_version = state_version + 1,
           last_status_at = v_now,
           updated_at = v_now
     where id = v_ride.id
     returning * into v_ride;
  end if;

  -- Antes do aceite, o ponto novo invalida a fila anterior e refaz o matching.
  if v_request.status = 'searching' then
    update public.ride_offers
       set status = 'expired',
           responded_at = coalesce(responded_at, v_now)
     where ride_request_id = v_request.id
       and status = 'pending';
    v_offers := public.create_nearby_driver_offers(v_request.id, 12);
  end if;

  update public.ride_route_changes
     set status = 'applied',
         payment_transaction_id = coalesce(p_transaction_id, payment_transaction_id),
         provider_refund_ids = coalesce(p_provider_refund_ids, '[]'::jsonb),
         applied_at = v_now,
         updated_at = v_now,
         failure_reason = null
   where id = v_change.id
   returning * into v_change;

  if v_ride.id is not null then
    insert into public.ride_status_events(
      ride_id, ride_request_id, actor_user_id, actor_role,
      previous_status, new_status, metadata
    ) values (
      v_ride.id, v_request.id, p_client_id, 'client',
      v_request.status, 'route_changed',
      jsonb_build_object(
        'route_change_id', v_change.id,
        'change_type', v_change.change_type,
        'old_price', v_change.old_price,
        'new_price', v_change.new_price,
        'price_delta', v_change.price_delta,
        'route_revision', v_ride.route_revision
      )
    );
  end if;

  return jsonb_build_object(
    'route_change', to_jsonb(v_change),
    'ride_request', to_jsonb(v_request),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) end,
    'offers_count', v_offers
  );
end;
$$;

create or replace function public.get_my_ride_route_change_rpc(
  p_route_change_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_change public.ride_route_changes;
  v_transaction public.payment_transactions;
begin
  select * into v_change
    from public.ride_route_changes
   where id = p_route_change_id
     and client_id = auth.uid();
  if not found then raise exception 'Alteração de rota não encontrada.'; end if;
  select * into v_transaction
    from public.payment_transactions
   where route_change_id = v_change.id
   order by created_at desc
   limit 1;
  return jsonb_build_object(
    'route_change', to_jsonb(v_change),
    'transaction', case when v_transaction.id is null then null else to_jsonb(v_transaction) end
  );
end;
$$;

-- O valor financeiro final é a soma líquida da tarifa original com ajustes.
create or replace function public.normalize_hybrid_payment_on_finish()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_paid_total numeric(12,2);
  v_reference text;
  v_paid_at timestamptz;
  v_fee_percent numeric(5,2);
begin
  if new.status = 'completed' and old.status is distinct from 'completed' then
    select
      coalesce(sum(amount - coalesce(refunded_amount,0)),0)::numeric(12,2),
      max(provider_payment_id),
      max(paid_at)
      into v_paid_total, v_reference, v_paid_at
      from public.payment_transactions
     where (ride_id = new.id or ride_request_id = new.ride_request_id)
       and status in ('approved','partially_refunded')
       and payment_purpose in ('ride_fare','route_adjustment');

    if v_paid_total > 0 then
      v_fee_percent := greatest(0, coalesce(
        nullif(new.fare_snapshot ->> 'platform_fee_percent','')::numeric,
        15
      ));
      new.final_price := v_paid_total;
      new.platform_fee := round((v_paid_total * v_fee_percent / 100)::numeric, 2);
      new.driver_earning := greatest(0, v_paid_total - new.platform_fee);
      new.payment_status := 'paid';
      new.payment_provider := 'stripe';
      new.payment_reference := v_reference;
      new.payment_confirmed_at := coalesce(v_paid_at, now());
      new.paid_at := coalesce(v_paid_at, new.paid_at, now());
    elsif old.payment_channel = 'physical' then
      new.payment_status := 'pending_driver_confirmation';
      new.payment_provider := 'driver_physical';
      new.payment_reference := null;
      new.paid_at := null;
    else
      new.payment_status := 'pending';
      new.payment_provider := 'stripe';
    end if;
  end if;
  return new;
end;
$$;

revoke all on function public.apply_ride_route_change_rpc(uuid,uuid,uuid,jsonb) from public, anon, authenticated;
grant execute on function public.apply_ride_route_change_rpc(uuid,uuid,uuid,jsonb) to service_role;
revoke all on function public.get_my_ride_route_change_rpc(uuid) from public, anon;
grant execute on function public.get_my_ride_route_change_rpc(uuid) to authenticated, service_role;

do $$
begin
  alter publication supabase_realtime add table public.ride_route_changes;
exception when duplicate_object then null;
end $$;

notify pgrst, 'reload schema';
