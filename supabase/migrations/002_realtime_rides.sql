-- Uber Clone MVP - Etapa 2
-- Solicitação de corrida, busca de motorista próximo, aceite seguro, realtime e finalização.

create extension if not exists postgis;

-- =====================================================
-- Ajustes incrementais nas tabelas preparadas na Etapa 1
-- =====================================================

alter table public.ride_requests
  add column if not exists payment_method text default 'cash',
  add column if not exists cancel_reason text,
  add column if not exists expired_at timestamptz;

alter table public.ride_offers
  add column if not exists distance_to_pickup_km numeric(10,2);

alter table public.rides
  add column if not exists cancel_reason text;

create index if not exists idx_ride_requests_status_created_at on public.ride_requests(status, created_at desc);
create index if not exists idx_ride_offers_request_status on public.ride_offers(ride_request_id, status);
create index if not exists idx_rides_status_created_at on public.rides(status, created_at desc);
create index if not exists idx_drivers_online_location on public.drivers using gist(current_location) where is_online = true and approval_status = 'approved';

-- =====================================================
-- Realtime publication
-- =====================================================

do $$
begin
  begin
    alter publication supabase_realtime add table public.ride_requests;
  exception when duplicate_object then null;
  end;

  begin
    alter publication supabase_realtime add table public.ride_offers;
  exception when duplicate_object then null;
  end;

  begin
    alter publication supabase_realtime add table public.rides;
  exception when duplicate_object then null;
  end;

  begin
    alter publication supabase_realtime add table public.ride_locations;
  exception when duplicate_object then null;
  end;

  begin
    alter publication supabase_realtime add table public.drivers;
  exception when duplicate_object then null;
  end;
end $$;

-- =====================================================
-- Helpers da Etapa 2
-- =====================================================

create or replace function public.haversine_km(
  p_lat1 double precision,
  p_lng1 double precision,
  p_lat2 double precision,
  p_lng2 double precision
)
returns numeric
language sql
immutable
as $$
  select round((st_distance(
    st_setsrid(st_makepoint(p_lng1, p_lat1), 4326)::geography,
    st_setsrid(st_makepoint(p_lng2, p_lat2), 4326)::geography
  ) / 1000)::numeric, 2);
$$;

create or replace function public.calculate_ride_estimate(
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_city text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_fare public.fare_settings;
  v_distance numeric(10,2);
  v_duration integer;
  v_price numeric(12,2);
begin
  select * into v_fare
  from public.fare_settings
  where active = true
    and (p_city is null or city = p_city)
  order by created_at desc
  limit 1;

  if not found then
    select
      uuid_generate_v4(), 'Padrão', 6.50, 2.35, 0.45, 12.00, 15.00, 5.00, true, now(), now()
    into v_fare;
  end if;

  v_distance := public.haversine_km(p_pickup_lat, p_pickup_lng, p_destination_lat, p_destination_lng);
  v_duration := greatest(5, ceil((v_distance / 32.0) * 60.0)::integer);
  v_price := greatest(
    v_fare.minimum_fare,
    round((v_fare.base_fare + (v_distance * v_fare.price_per_km) + (v_duration * v_fare.price_per_minute))::numeric, 2)
  );

  return jsonb_build_object(
    'distance_km', v_distance,
    'duration_min', v_duration,
    'estimated_price', v_price,
    'base_fare', v_fare.base_fare,
    'price_per_km', v_fare.price_per_km,
    'price_per_minute', v_fare.price_per_minute,
    'minimum_fare', v_fare.minimum_fare,
    'platform_fee_percent', v_fare.platform_fee_percent,
    'search_radius_km', v_fare.search_radius_km
  );
end;
$$;

create or replace function public.request_ride_rpc(
  p_pickup_address text,
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_address text,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_payment_method text default 'cash',
  p_city text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile public.profiles;
  v_estimate jsonb;
  v_pickup geography(Point, 4326);
  v_destination geography(Point, 4326);
  v_request public.ride_requests;
  v_driver record;
  v_radius_km numeric;
  v_offers_count integer := 0;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_profile from public.profiles where id = v_user_id;

  if not found or v_profile.status <> 'active' then
    raise exception 'Perfil inválido ou bloqueado.';
  end if;

  if exists (
    select 1 from public.ride_requests rr
    where rr.client_id = v_user_id
      and rr.status in ('searching', 'accepted', 'driver_arriving', 'in_progress')
  ) then
    raise exception 'Você já possui uma corrida ativa.';
  end if;

  v_pickup := st_setsrid(st_makepoint(p_pickup_lng, p_pickup_lat), 4326)::geography;
  v_destination := st_setsrid(st_makepoint(p_destination_lng, p_destination_lat), 4326)::geography;
  v_estimate := public.calculate_ride_estimate(p_pickup_lat, p_pickup_lng, p_destination_lat, p_destination_lng, p_city);
  v_radius_km := coalesce((v_estimate ->> 'search_radius_km')::numeric, 5);

  insert into public.ride_requests (
    client_id,
    pickup_address,
    pickup_lat,
    pickup_lng,
    pickup_location,
    destination_address,
    destination_lat,
    destination_lng,
    destination_location,
    estimated_distance_km,
    estimated_duration_min,
    estimated_price,
    payment_method,
    status
  ) values (
    v_user_id,
    p_pickup_address,
    p_pickup_lat,
    p_pickup_lng,
    v_pickup,
    p_destination_address,
    p_destination_lat,
    p_destination_lng,
    v_destination,
    (v_estimate ->> 'distance_km')::numeric,
    (v_estimate ->> 'duration_min')::integer,
    (v_estimate ->> 'estimated_price')::numeric,
    coalesce(p_payment_method, 'cash'),
    'searching'
  ) returning * into v_request;

  for v_driver in
    select
      d.id,
      round((st_distance(d.current_location, v_pickup) / 1000)::numeric, 2) as distance_km
    from public.drivers d
    where d.approval_status = 'approved'
      and d.is_online = true
      and d.current_location is not null
      and d.last_location_at > now() - interval '15 minutes'
      and st_dwithin(d.current_location, v_pickup, v_radius_km * 1000)
      and not exists (
        select 1
        from public.rides r
        where r.driver_id = d.id
          and r.status in ('accepted', 'driver_arriving', 'in_progress')
      )
    order by d.current_location <-> v_pickup
    limit 8
  loop
    insert into public.ride_offers (ride_request_id, driver_id, status, distance_to_pickup_km)
    values (v_request.id, v_driver.id, 'pending', v_driver.distance_km)
    on conflict (ride_request_id, driver_id) do nothing;

    v_offers_count := v_offers_count + 1;
  end loop;

  if v_offers_count = 0 then
    -- A corrida continua em searching para permitir novas tentativas/refresh em tempo real.
    null;
  end if;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'estimate', v_estimate,
    'offers_count', v_offers_count
  );
end;
$$;

create or replace function public.accept_ride_rpc(p_ride_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_vehicle public.vehicles;
  v_request public.ride_requests;
  v_ride public.rides;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  for update;

  if not found then
    raise exception 'Cadastro de motorista não encontrado.';
  end if;

  if v_driver.approval_status <> 'approved' or v_driver.is_online is not true then
    raise exception 'Motorista precisa estar aprovado e online.';
  end if;

  if not exists (
    select 1 from public.ride_offers ro
    where ro.ride_request_id = p_ride_request_id
      and ro.driver_id = v_driver.id
      and ro.status = 'pending'
  ) then
    raise exception 'Oferta indisponível para este motorista.';
  end if;

  select * into v_request
  from public.ride_requests
  where id = p_ride_request_id
  for update;

  if not found or v_request.status <> 'searching' then
    raise exception 'Corrida não está mais disponível.';
  end if;

  select * into v_vehicle
  from public.vehicles
  where driver_id = v_driver.id
    and coalesce(status, 'active') in ('active', 'approved', 'pending')
  order by case when status in ('active', 'approved') then 0 else 1 end, created_at desc
  limit 1;

  update public.ride_requests
     set status = 'accepted',
         selected_driver_id = v_driver.id,
         accepted_at = now(),
         updated_at = now()
   where id = p_ride_request_id
   returning * into v_request;

  update public.ride_offers
     set status = 'accepted', responded_at = now()
   where ride_request_id = p_ride_request_id and driver_id = v_driver.id;

  update public.ride_offers
     set status = 'expired', responded_at = now()
   where ride_request_id = p_ride_request_id and driver_id <> v_driver.id and status = 'pending';

  insert into public.rides (
    ride_request_id,
    client_id,
    driver_id,
    vehicle_id,
    pickup_address,
    pickup_lat,
    pickup_lng,
    destination_address,
    destination_lat,
    destination_lng,
    distance_km,
    duration_min,
    final_price,
    payment_method,
    payment_status,
    status
  ) values (
    v_request.id,
    v_request.client_id,
    v_driver.id,
    v_vehicle.id,
    v_request.pickup_address,
    v_request.pickup_lat,
    v_request.pickup_lng,
    v_request.destination_address,
    v_request.destination_lat,
    v_request.destination_lng,
    v_request.estimated_distance_km,
    v_request.estimated_duration_min,
    v_request.estimated_price,
    v_request.payment_method,
    'pending',
    'driver_arriving'
  ) returning * into v_ride;

  update public.ride_requests
     set status = 'driver_arriving', updated_at = now()
   where id = v_request.id;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', to_jsonb(v_ride),
    'driver', to_jsonb(v_driver),
    'vehicle', to_jsonb(v_vehicle)
  );
end;
$$;

create or replace function public.reject_ride_offer_rpc(p_ride_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver_id uuid;
begin
  select d.id into v_driver_id from public.drivers d where d.user_id = v_user_id;
  if v_driver_id is null then
    raise exception 'Motorista não encontrado.';
  end if;

  update public.ride_offers
     set status = 'rejected', responded_at = now()
   where ride_request_id = p_ride_request_id
     and driver_id = v_driver_id
     and status = 'pending';

  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.update_driver_location_rpc(
  p_lat double precision,
  p_lng double precision
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_location geography(Point, 4326);
  v_ride public.rides;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_driver from public.drivers where user_id = v_user_id;

  if not found or v_driver.approval_status <> 'approved' then
    raise exception 'Motorista não aprovado.';
  end if;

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
    and status in ('accepted', 'driver_arriving', 'in_progress')
  order by created_at desc
  limit 1;

  if found then
    insert into public.ride_locations (ride_id, driver_id, lat, lng, location)
    values (v_ride.id, v_driver.id, p_lat, p_lng, v_location);
  end if;

  return jsonb_build_object('driver', to_jsonb(v_driver), 'active_ride', to_jsonb(v_ride));
end;
$$;

create or replace function public.start_ride_rpc(p_ride_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver_id uuid;
  v_ride public.rides;
begin
  select d.id into v_driver_id
  from public.drivers d
  where d.user_id = v_user_id
    and d.approval_status = 'approved';

  if v_driver_id is null then
    raise exception 'Motorista não aprovado.';
  end if;

  update public.rides
     set status = 'in_progress', started_at = coalesce(started_at, now()), updated_at = now()
   where id = p_ride_id
     and driver_id = v_driver_id
     and status in ('accepted', 'driver_arriving')
   returning * into v_ride;

  if not found then
    raise exception 'Corrida não encontrada para iniciar.';
  end if;

  update public.ride_requests
     set status = 'in_progress', updated_at = now()
   where id = v_ride.ride_request_id;

  return jsonb_build_object('ride', to_jsonb(v_ride));
end;
$$;

create or replace function public.finish_ride_rpc(
  p_ride_id uuid,
  p_distance_km numeric default null,
  p_duration_min integer default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver_id uuid;
  v_ride public.rides;
  v_fare public.fare_settings;
  v_distance numeric(10,2);
  v_duration integer;
  v_final_price numeric(12,2);
  v_platform_fee numeric(12,2);
  v_driver_earning numeric(12,2);
begin
  select d.id into v_driver_id
  from public.drivers d
  where d.user_id = v_user_id
    and d.approval_status = 'approved';

  if v_driver_id is null then
    raise exception 'Motorista não aprovado.';
  end if;

  select * into v_ride
  from public.rides
  where id = p_ride_id
    and driver_id = v_driver_id
    and status = 'in_progress'
  for update;

  if not found then
    raise exception 'Corrida não encontrada para finalizar.';
  end if;

  select * into v_fare from public.fare_settings where active = true order by created_at desc limit 1;

  v_distance := coalesce(p_distance_km, v_ride.distance_km, 0);
  v_duration := coalesce(p_duration_min, v_ride.duration_min, 0);

  if found then
    v_final_price := greatest(
      v_fare.minimum_fare,
      round((v_fare.base_fare + (v_distance * v_fare.price_per_km) + (v_duration * v_fare.price_per_minute))::numeric, 2)
    );
    v_platform_fee := round((v_final_price * v_fare.platform_fee_percent / 100)::numeric, 2);
  else
    v_final_price := coalesce(v_ride.final_price, 0);
    v_platform_fee := 0;
  end if;

  v_driver_earning := greatest(0, v_final_price - v_platform_fee);

  update public.rides
     set status = 'completed',
         finished_at = now(),
         distance_km = v_distance,
         duration_min = v_duration,
         final_price = v_final_price,
         platform_fee = v_platform_fee,
         driver_earning = v_driver_earning,
         payment_status = 'paid',
         updated_at = now()
   where id = p_ride_id
   returning * into v_ride;

  update public.ride_requests
     set status = 'completed', updated_at = now()
   where id = v_ride.ride_request_id;

  update public.drivers
     set total_trips = total_trips + 1,
         is_online = true,
         updated_at = now()
   where id = v_driver_id;

  return jsonb_build_object('ride', to_jsonb(v_ride));
end;
$$;

create or replace function public.cancel_ride_rpc(
  p_ride_request_id uuid default null,
  p_ride_id uuid default null,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_is_admin boolean := public.is_admin();
  v_driver_id uuid;
  v_request public.ride_requests;
  v_ride public.rides;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select d.id into v_driver_id from public.drivers d where d.user_id = v_user_id;

  if p_ride_id is not null then
    select * into v_ride from public.rides where id = p_ride_id for update;
    if not found then
      raise exception 'Corrida não encontrada.';
    end if;
    p_ride_request_id := v_ride.ride_request_id;
  end if;

  select * into v_request from public.ride_requests where id = p_ride_request_id for update;
  if not found then
    raise exception 'Solicitação não encontrada.';
  end if;

  if not (
    v_is_admin
    or v_request.client_id = v_user_id
    or v_request.selected_driver_id = v_driver_id
    or exists (
      select 1 from public.ride_offers ro
      where ro.ride_request_id = v_request.id
        and ro.driver_id = v_driver_id
    )
  ) then
    raise exception 'Você não tem permissão para cancelar esta corrida.';
  end if;

  update public.ride_requests
     set status = 'cancelled',
         cancelled_at = now(),
         cancel_reason = p_reason,
         updated_at = now()
   where id = v_request.id
   returning * into v_request;

  update public.ride_offers
     set status = 'expired', responded_at = coalesce(responded_at, now())
   where ride_request_id = v_request.id and status = 'pending';

  update public.rides
     set status = 'cancelled',
         cancel_reason = p_reason,
         updated_at = now()
   where ride_request_id = v_request.id
     and status <> 'completed'
   returning * into v_ride;

  return jsonb_build_object('ride_request', to_jsonb(v_request), 'ride', to_jsonb(v_ride));
end;
$$;

create or replace function public.expire_old_ride_requests()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
begin
  update public.ride_requests
     set status = 'expired', expired_at = now(), updated_at = now()
   where status = 'searching'
     and created_at < now() - interval '5 minutes';

  get diagnostics v_count = row_count;

  update public.ride_offers
     set status = 'expired', responded_at = now()
   where status = 'pending'
     and ride_request_id in (
       select id from public.ride_requests where status = 'expired'
     );

  return v_count;
end;
$$;

grant execute on function public.calculate_ride_estimate(double precision, double precision, double precision, double precision, text) to authenticated;
grant execute on function public.request_ride_rpc(text, double precision, double precision, text, double precision, double precision, text, text) to authenticated;
grant execute on function public.accept_ride_rpc(uuid) to authenticated;
grant execute on function public.reject_ride_offer_rpc(uuid) to authenticated;
grant execute on function public.update_driver_location_rpc(double precision, double precision) to authenticated;
grant execute on function public.start_ride_rpc(uuid) to authenticated;
grant execute on function public.finish_ride_rpc(uuid, numeric, integer) to authenticated;
grant execute on function public.cancel_ride_rpc(uuid, uuid, text) to authenticated;

-- =====================================================
-- RLS complementares de leitura para a Etapa 2
-- Gravações críticas continuam via RPC/Edge Functions.
-- =====================================================

drop policy if exists "ride_offers_client_can_read_own_request_offers" on public.ride_offers;
create policy "ride_offers_client_can_read_own_request_offers"
on public.ride_offers for select
to authenticated
using (
  exists (
    select 1 from public.ride_requests rr
    where rr.id = ride_offers.ride_request_id
      and rr.client_id = auth.uid()
  )
);

drop policy if exists "ride_locations_driver_can_insert_own_active" on public.ride_locations;
create policy "ride_locations_driver_can_insert_own_active"
on public.ride_locations for insert
to authenticated
with check (
  exists (
    select 1 from public.drivers d
    where d.id = ride_locations.driver_id
      and d.user_id = auth.uid()
      and d.approval_status = 'approved'
  )
);

-- Views úteis para o painel admin.
create or replace view public.admin_ride_overview as
select
  r.id,
  r.status,
  r.created_at,
  r.started_at,
  r.finished_at,
  r.final_price,
  r.driver_earning,
  r.platform_fee,
  c.name as client_name,
  dp.name as driver_name,
  v.brand,
  v.model,
  v.plate,
  r.pickup_address,
  r.destination_address
from public.rides r
left join public.profiles c on c.id = r.client_id
left join public.drivers d on d.id = r.driver_id
left join public.profiles dp on dp.id = d.user_id
left join public.vehicles v on v.id = r.vehicle_id;
