-- Etapa 6.13 - Corrida completa ponta a ponta
-- Estados: searching -> driver_arriving -> driver_arrived -> in_progress -> completed
-- Inclui restauração, confirmação de embarque, auditoria de status e fechamento por percurso real.

create extension if not exists pgcrypto;
create extension if not exists postgis;

-- =====================================================
-- Schema operacional
-- =====================================================

alter table public.ride_requests
  add column if not exists driver_arrived_at timestamptz,
  add column if not exists boarding_confirmed_at timestamptz,
  add column if not exists completed_at timestamptz,
  add column if not exists state_version integer not null default 1;

alter table public.rides
  add column if not exists driver_arrived_at timestamptz,
  add column if not exists boarding_code text,
  add column if not exists boarding_confirmed_at timestamptz,
  add column if not exists actual_distance_km numeric(10,2),
  add column if not exists actual_duration_min integer,
  add column if not exists last_status_at timestamptz not null default now(),
  add column if not exists state_version integer not null default 1;

alter table public.ride_requests drop constraint if exists ride_requests_status_check;
alter table public.ride_requests
  add constraint ride_requests_status_check
  check (status in ('searching', 'accepted', 'driver_arriving', 'driver_arrived', 'in_progress', 'completed', 'cancelled', 'expired'));

alter table public.rides drop constraint if exists rides_status_check;
alter table public.rides
  add constraint rides_status_check
  check (status in ('accepted', 'driver_arriving', 'driver_arrived', 'in_progress', 'completed', 'cancelled'));

create table if not exists public.ride_status_events (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid references public.rides(id) on delete cascade,
  ride_request_id uuid references public.ride_requests(id) on delete cascade,
  actor_user_id uuid references public.profiles(id),
  actor_role text,
  previous_status text,
  new_status text not null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists idx_ride_status_events_ride_created
  on public.ride_status_events(ride_id, created_at desc);
create index if not exists idx_ride_status_events_request_created
  on public.ride_status_events(ride_request_id, created_at desc);
create index if not exists idx_ride_locations_ride_created
  on public.ride_locations(ride_id, created_at);

-- Corrige estados duplicados deixados por testes anteriores antes dos índices únicos.
with ranked as (
  select id,
         row_number() over (partition by client_id order by created_at desc, id desc) as rn
  from public.ride_requests
  where status in ('searching','accepted','driver_arriving','driver_arrived','in_progress')
)
update public.ride_requests rr
   set status = 'cancelled',
       cancel_reason = coalesce(cancel_reason, 'Corrida duplicada encerrada na atualização 6.13'),
       cancelled_at = coalesce(cancelled_at, now()),
       updated_at = now()
from ranked r
where rr.id = r.id and r.rn > 1;

with ranked as (
  select id,
         row_number() over (partition by driver_id order by created_at desc, id desc) as rn
  from public.rides
  where status in ('accepted','driver_arriving','driver_arrived','in_progress')
)
update public.rides r
   set status = 'cancelled',
       cancel_reason = coalesce(cancel_reason, 'Corrida duplicada encerrada na atualização 6.13'),
       updated_at = now()
from ranked x
where r.id = x.id and x.rn > 1;
create unique index if not exists uq_active_ride_request_per_client
  on public.ride_requests(client_id)
  where status in ('searching','accepted','driver_arriving','driver_arrived','in_progress');
create unique index if not exists uq_active_ride_per_driver
  on public.rides(driver_id)
  where status in ('accepted','driver_arriving','driver_arrived','in_progress');

alter table public.ride_status_events enable row level security;

drop policy if exists ride_status_events_participants_select on public.ride_status_events;
create policy ride_status_events_participants_select
on public.ride_status_events for select
to authenticated
using (
  public.is_admin()
  or exists (
    select 1
    from public.rides r
    left join public.drivers d on d.id = r.driver_id
    where r.id = ride_status_events.ride_id
      and (r.client_id = auth.uid() or d.user_id = auth.uid())
  )
);

-- Eventos são gravados apenas por funções/trigger security definer.
drop policy if exists ride_status_events_no_direct_insert on public.ride_status_events;
create policy ride_status_events_no_direct_insert
on public.ride_status_events for insert
to authenticated
with check (false);

-- =====================================================
-- Auditoria automática de transições
-- =====================================================

create or replace function public.log_ride_status_transition()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request_id uuid;
  v_actor_role text;
begin
  if tg_table_name = 'rides' then
    v_request_id := new.ride_request_id;
  else
    v_request_id := new.id;
  end if;

  select role into v_actor_role from public.profiles where id = auth.uid();

  if tg_op = 'INSERT' or old.status is distinct from new.status then
    insert into public.ride_status_events (
      ride_id,
      ride_request_id,
      actor_user_id,
      actor_role,
      previous_status,
      new_status,
      metadata
    ) values (
      case when tg_table_name = 'rides' then new.id else null end,
      v_request_id,
      auth.uid(),
      coalesce(v_actor_role, 'system'),
      case when tg_op = 'INSERT' then null else old.status end,
      new.status,
      jsonb_build_object('source_table', tg_table_name)
    );
  end if;
  return new;
end;
$$;

drop trigger if exists trg_rides_status_event on public.rides;
create trigger trg_rides_status_event
after insert or update of status on public.rides
for each row execute function public.log_ride_status_transition();

drop trigger if exists trg_ride_requests_status_event on public.ride_requests;
create trigger trg_ride_requests_status_event
after insert or update of status on public.ride_requests
for each row execute function public.log_ride_status_transition();

-- =====================================================
-- Aceite transacional com código de embarque
-- =====================================================

create or replace function public.accept_ride_rpc(p_ride_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_vehicle public.vehicles;
  v_request public.ride_requests;
  v_ride public.rides;
  v_boarding_code text;
begin
  if v_user_id is null then raise exception 'Usuário não autenticado.'; end if;

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  for update;

  if not found then raise exception 'Cadastro de motorista não encontrado.'; end if;
  if v_driver.approval_status <> 'approved' or v_driver.is_online is not true then
    raise exception 'Motorista precisa estar aprovado e online.';
  end if;

  if exists (
    select 1 from public.rides
    where driver_id = v_driver.id
      and status in ('accepted','driver_arriving','driver_arrived','in_progress')
  ) then
    raise exception 'Você já possui uma corrida ativa.';
  end if;

  select * into v_request
  from public.ride_requests
  where id = p_ride_request_id
  for update;

  if not found or v_request.status <> 'searching' then
    raise exception 'Corrida não está mais disponível.';
  end if;

  if not exists (
    select 1 from public.ride_offers
    where ride_request_id = p_ride_request_id
      and driver_id = v_driver.id
      and status = 'pending'
  ) then
    raise exception 'Oferta indisponível para este motorista.';
  end if;

  select * into v_vehicle
  from public.vehicles
  where driver_id = v_driver.id
    and coalesce(status, 'pending') in ('active','approved')
  order by
    case when coalesce(is_primary, false) then 0 else 1 end,
    updated_at desc nulls last,
    created_at desc
  limit 1;

  if not found then
    raise exception 'Cadastre e aprove um veículo antes de aceitar corridas.';
  end if;

  v_boarding_code := lpad((floor(random() * 10000))::integer::text, 4, '0');

  update public.ride_requests
     set status = 'driver_arriving',
         selected_driver_id = v_driver.id,
         accepted_at = now(),
         state_version = state_version + 1,
         updated_at = now()
   where id = p_ride_request_id
   returning * into v_request;

  update public.ride_offers
     set status = case when driver_id = v_driver.id then 'accepted' else 'expired' end,
         responded_at = now()
   where ride_request_id = p_ride_request_id
     and status = 'pending';

  insert into public.rides (
    ride_request_id, client_id, driver_id, vehicle_id,
    pickup_address, pickup_lat, pickup_lng,
    destination_address, destination_lat, destination_lng,
    distance_km, duration_min, final_price,
    payment_method, payment_status, vehicle_category,
    boarding_code, status, last_status_at
  ) values (
    v_request.id, v_request.client_id, v_driver.id, v_vehicle.id,
    v_request.pickup_address, v_request.pickup_lat, v_request.pickup_lng,
    v_request.destination_address, v_request.destination_lat, v_request.destination_lng,
    v_request.estimated_distance_km, v_request.estimated_duration_min, v_request.estimated_price,
    v_request.payment_method, 'pending', v_request.vehicle_category,
    v_boarding_code, 'driver_arriving', now()
  ) returning * into v_ride;

  if v_driver.current_lat is not null and v_driver.current_lng is not null then
    insert into public.ride_locations (ride_id, driver_id, lat, lng, location)
    values (
      v_ride.id, v_driver.id, v_driver.current_lat, v_driver.current_lng,
      st_setsrid(st_makepoint(v_driver.current_lng, v_driver.current_lat), 4326)::geography
    );
  end if;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', to_jsonb(v_ride) - 'boarding_code',
    'driver', to_jsonb(v_driver),
    'vehicle', to_jsonb(v_vehicle)
  );
end;
$$;

-- =====================================================
-- Chegada e confirmação de embarque
-- =====================================================

create or replace function public.mark_driver_arrived_rpc(p_ride_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_ride public.rides;
begin
  select * into v_driver from public.drivers where user_id = v_user_id limit 1;
  if not found then raise exception 'Motorista não encontrado.'; end if;

  select * into v_ride from public.rides where id = p_ride_id for update;
  if not found or v_ride.driver_id <> v_driver.id then raise exception 'Corrida inválida.'; end if;
  if v_ride.status not in ('accepted','driver_arriving') then
    raise exception 'A corrida não está no estado de chegada.';
  end if;

  update public.rides
     set status = 'driver_arrived',
         driver_arrived_at = coalesce(driver_arrived_at, now()),
         last_status_at = now(),
         state_version = state_version + 1,
         updated_at = now()
   where id = p_ride_id
   returning * into v_ride;

  update public.ride_requests
     set status = 'driver_arrived',
         driver_arrived_at = coalesce(driver_arrived_at, now()),
         state_version = state_version + 1,
         updated_at = now()
   where id = v_ride.ride_request_id;

  return jsonb_build_object('ride', to_jsonb(v_ride) - 'boarding_code');
end;
$$;

drop function if exists public.start_ride_rpc(uuid);

create or replace function public.start_ride_rpc(
  p_ride_id uuid,
  p_boarding_code text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_ride public.rides;
begin
  select * into v_driver from public.drivers where user_id = v_user_id limit 1;
  if not found then raise exception 'Motorista não encontrado.'; end if;

  select * into v_ride from public.rides where id = p_ride_id for update;
  if not found or v_ride.driver_id <> v_driver.id then raise exception 'Corrida inválida.'; end if;
  if v_ride.status <> 'driver_arrived' then
    raise exception 'Confirme primeiro que você chegou ao local de partida.';
  end if;
  if v_ride.boarding_code is not null and trim(coalesce(p_boarding_code, '')) <> v_ride.boarding_code then
    raise exception 'Código de embarque inválido.';
  end if;

  update public.rides
     set status = 'in_progress',
         boarding_confirmed_at = coalesce(boarding_confirmed_at, now()),
         started_at = coalesce(started_at, now()),
         last_status_at = now(),
         state_version = state_version + 1,
         updated_at = now()
   where id = p_ride_id
   returning * into v_ride;

  update public.ride_requests
     set status = 'in_progress',
         boarding_confirmed_at = coalesce(boarding_confirmed_at, now()),
         state_version = state_version + 1,
         updated_at = now()
   where id = v_ride.ride_request_id;

  return jsonb_build_object('ride', to_jsonb(v_ride) - 'boarding_code');
end;
$$;

-- =====================================================
-- Finalização com distância/duração observadas
-- =====================================================

create or replace function public.finish_ride_rpc(
  p_ride_id uuid,
  p_distance_km numeric default null,
  p_duration_min integer default null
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
  v_fare public.fare_settings;
  v_tracked_distance numeric(10,2);
  v_distance numeric(10,2);
  v_duration integer;
  v_price numeric(12,2);
  v_fee numeric(12,2);
  v_earning numeric(12,2);
  v_multiplier numeric := 1;
begin
  select * into v_driver from public.drivers where user_id = v_user_id limit 1;
  if not found then raise exception 'Motorista não encontrado.'; end if;

  select * into v_ride from public.rides where id = p_ride_id for update;
  if not found or v_ride.driver_id <> v_driver.id then raise exception 'Corrida inválida.'; end if;
  if v_ride.status <> 'in_progress' then raise exception 'A corrida não está em andamento.'; end if;

  select round((coalesce(sum(st_distance(location, previous_location)), 0) / 1000)::numeric, 2)
  into v_tracked_distance
  from (
    select location, lag(location) over (order by created_at, id) as previous_location
    from public.ride_locations
    where ride_id = p_ride_id
      and created_at >= coalesce(v_ride.started_at, v_ride.created_at)
  ) positions
  where previous_location is not null;

  v_distance := greatest(
    0.1,
    coalesce(p_distance_km, nullif(v_tracked_distance, 0), v_ride.distance_km, 0.1)
  );
  v_duration := greatest(
    1,
    coalesce(p_duration_min, ceil(extract(epoch from (now() - coalesce(v_ride.started_at, now()))) / 60)::integer, v_ride.duration_min, 1)
  );

  select * into v_fare
  from public.fare_settings
  where active = true
  order by created_at desc
  limit 1;

  if found then
    if coalesce(v_ride.vehicle_category, '') in ('x_moto','moto') then v_multiplier := .68;
    elsif coalesce(v_ride.vehicle_category, '') in ('x_comfort','comfort') then v_multiplier := 1.12;
    elsif coalesce(v_ride.vehicle_category, '') in ('x_black','black','premium') then v_multiplier := 1.38;
    end if;

    v_price := greatest(
      v_fare.minimum_fare,
      round((v_fare.base_fare + v_distance * v_fare.price_per_km + v_duration * v_fare.price_per_minute) * v_multiplier, 2)
    );
    v_fee := round(v_price * coalesce(v_fare.platform_fee_percent, 15) / 100, 2);
  else
    v_price := coalesce(v_ride.final_price, 0);
    v_fee := round(v_price * .15, 2);
  end if;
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

  return jsonb_build_object('ride', to_jsonb(v_ride) - 'boarding_code');
end;
$$;

-- Atualização de localização durante todos os estados operacionais.
create or replace function public.update_driver_location_rpc(
  p_lat double precision,
  p_lng double precision
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_location geography(Point, 4326);
  v_ride public.rides;
  v_refresh jsonb := null;
begin
  if v_user_id is null then raise exception 'Usuário não autenticado.'; end if;
  select * into v_driver from public.drivers where user_id = v_user_id limit 1;
  if not found or v_driver.approval_status <> 'approved' then raise exception 'Motorista não aprovado.'; end if;

  v_location := st_setsrid(st_makepoint(p_lng, p_lat), 4326)::geography;
  update public.drivers
     set current_lat = p_lat,
         current_lng = p_lng,
         current_location = v_location,
         last_location_at = now(),
         updated_at = now()
   where id = v_driver.id
   returning * into v_driver;

  select * into v_ride
  from public.rides
  where driver_id = v_driver.id
    and status in ('accepted','driver_arriving','driver_arrived','in_progress')
  order by created_at desc
  limit 1;

  if found then
    insert into public.ride_locations (ride_id, driver_id, lat, lng, location)
    values (v_ride.id, v_driver.id, p_lat, p_lng, v_location);
  elsif v_driver.is_online is true then
    v_refresh := public.refresh_driver_available_offers_rpc();
  end if;

  return jsonb_build_object(
    'driver', to_jsonb(v_driver),
    'active_ride', case when v_ride.id is null then null else to_jsonb(v_ride) - 'boarding_code' end,
    'matching', v_refresh
  );
end;
$$;

-- =====================================================
-- Restauração completa dos dois apps
-- =====================================================

create or replace function public.get_my_active_ride_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_request public.ride_requests;
  v_ride public.rides;
  v_driver public.drivers;
  v_driver_profile public.profiles;
  v_vehicle public.vehicles;
  v_offers_count integer := 0;
begin
  if v_user_id is null then raise exception 'Usuário não autenticado.'; end if;

  select * into v_request
  from public.ride_requests
  where client_id = v_user_id
    and status in ('searching','accepted','driver_arriving','driver_arrived','in_progress')
  order by created_at desc
  limit 1;

  if not found then
    return jsonb_build_object('ride_request', null, 'ride', null, 'driver', null, 'driver_profile', null, 'vehicle', null, 'offers_count', 0);
  end if;

  select * into v_ride from public.rides where ride_request_id = v_request.id limit 1;
  if v_ride.driver_id is not null then
    select * into v_driver from public.drivers where id = v_ride.driver_id;
    select * into v_driver_profile from public.profiles where id = v_driver.user_id;
  end if;
  if v_ride.vehicle_id is not null then select * into v_vehicle from public.vehicles where id = v_ride.vehicle_id; end if;
  select count(*)::integer into v_offers_count from public.ride_offers where ride_request_id = v_request.id;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) end,
    'driver', case when v_driver.id is null then null else to_jsonb(v_driver) end,
    'driver_profile', case when v_driver_profile.id is null then null else to_jsonb(v_driver_profile) end,
    'vehicle', case when v_vehicle.id is null then null else to_jsonb(v_vehicle) end,
    'boarding_code', case when v_ride.id is null then null else v_ride.boarding_code end,
    'offers_count', coalesce(v_offers_count, 0)
  );
end;
$$;

create or replace function public.get_driver_active_ride_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_ride public.rides;
  v_client public.profiles;
  v_vehicle public.vehicles;
  v_offer public.ride_offers;
begin
  if v_user_id is null then raise exception 'Usuário não autenticado.'; end if;
  select * into v_driver from public.drivers where user_id = v_user_id limit 1;
  if not found then return jsonb_build_object('driver', null, 'ride', null, 'client', null, 'vehicle', null, 'offer', null); end if;

  select * into v_ride
  from public.rides
  where driver_id = v_driver.id
    and status in ('accepted','driver_arriving','driver_arrived','in_progress')
  order by created_at desc
  limit 1;

  if v_ride.client_id is not null then select * into v_client from public.profiles where id = v_ride.client_id; end if;
  if v_ride.vehicle_id is not null then select * into v_vehicle from public.vehicles where id = v_ride.vehicle_id; end if;
  select * into v_offer from public.ride_offers where driver_id = v_driver.id and status = 'pending' order by sent_at desc limit 1;

  return jsonb_build_object(
    'driver', to_jsonb(v_driver),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) - 'boarding_code' end,
    'client', case when v_client.id is null then null else to_jsonb(v_client) end,
    'vehicle', case when v_vehicle.id is null then null else to_jsonb(v_vehicle) end,
    'offer', case when v_offer.id is null then null else to_jsonb(v_offer) end
  );
end;
$$;

-- Timeline para detalhes/histórico.
create or replace function public.get_ride_timeline_rpc(p_ride_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver_id uuid;
  v_ride public.rides;
  v_items jsonb;
begin
  select id into v_driver_id from public.drivers where user_id = v_user_id limit 1;
  select * into v_ride from public.rides where id = p_ride_id;
  if not found then raise exception 'Corrida não encontrada.'; end if;
  if not (public.is_admin() or v_ride.client_id = v_user_id or v_ride.driver_id = v_driver_id) then
    raise exception 'Sem permissão para esta corrida.';
  end if;

  select coalesce(jsonb_agg(to_jsonb(e) order by e.created_at), '[]'::jsonb)
    into v_items
  from public.ride_status_events e
  where e.ride_id = p_ride_id
     or (e.ride_id is null
         and e.ride_request_id = v_ride.ride_request_id
         and e.new_status in ('searching','expired'));

  return jsonb_build_object('items', v_items);
end;
$$;

-- Realtime
DO $$
begin
  begin alter publication supabase_realtime add table public.ride_status_events;
  exception when duplicate_object then null; when undefined_object then null;
  end;
end $$;

grant execute on function public.accept_ride_rpc(uuid) to authenticated;
grant execute on function public.mark_driver_arrived_rpc(uuid) to authenticated;
grant execute on function public.start_ride_rpc(uuid, text) to authenticated;
grant execute on function public.finish_ride_rpc(uuid, numeric, integer) to authenticated;
grant execute on function public.get_my_active_ride_rpc() to authenticated;
grant execute on function public.get_driver_active_ride_rpc() to authenticated;
grant execute on function public.get_ride_timeline_rpc(uuid) to authenticated;

notify pgrst, 'reload schema';
