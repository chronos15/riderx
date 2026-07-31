-- Uber Clone MVP - Etapa 4
-- Correção robusta do matching de corridas + categorias de veículo + base para Places/Directions.

create extension if not exists pgcrypto;
create extension if not exists postgis;

-- =====================================================
-- Categorias e tarifa por categoria
-- =====================================================

create table if not exists public.vehicle_categories (
  code text primary key,
  name text not null,
  description text,
  icon text,
  sort_order integer not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.fare_category_settings (
  id uuid primary key default gen_random_uuid(),
  category_code text not null references public.vehicle_categories(code),
  rate_multiplier numeric(10,2) not null default 1.00,
  minimum_multiplier numeric(10,2) not null default 1.00,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(category_code)
);

alter table public.ride_requests
  add column if not exists vehicle_category text not null default 'x_compact';

alter table public.rides
  add column if not exists vehicle_category text not null default 'x_compact';

insert into public.vehicle_categories (code, name, description, icon, sort_order, active)
values
  ('x_compact', 'X Compact', 'Opção econômica para o dia a dia.', 'directions_car', 1, true),
  ('x_comfort', 'X Comfort', 'Carros mais confortáveis e motoristas bem avaliados.', 'airline_seat_recline_extra', 2, true),
  ('x_premium', 'X Premium', 'Experiência superior com veículos selecionados.', 'workspace_premium', 3, true),
  ('x_xl', 'X XL', 'Mais espaço para grupos e bagagens.', 'airport_shuttle', 4, true)
on conflict (code) do update
set name = excluded.name,
    description = excluded.description,
    icon = excluded.icon,
    sort_order = excluded.sort_order,
    active = excluded.active,
    updated_at = now();

insert into public.fare_category_settings (category_code, rate_multiplier, minimum_multiplier, active)
values
  ('x_compact', 1.00, 1.00, true),
  ('x_comfort', 1.28, 1.20, true),
  ('x_premium', 1.65, 1.45, true),
  ('x_xl', 1.95, 1.70, true)
on conflict (category_code) do update
set rate_multiplier = excluded.rate_multiplier,
    minimum_multiplier = excluded.minimum_multiplier,
    active = excluded.active,
    updated_at = now();

alter table public.vehicle_categories enable row level security;
alter table public.fare_category_settings enable row level security;

do $$
begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'vehicle_categories' and policyname = 'vehicle_categories_read') then
    create policy "vehicle_categories_read"
    on public.vehicle_categories for select
    to authenticated
    using (active = true or public.is_admin());
  end if;

  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'vehicle_categories' and policyname = 'vehicle_categories_admin_write') then
    create policy "vehicle_categories_admin_write"
    on public.vehicle_categories for all
    to authenticated
    using (public.is_admin())
    with check (public.is_admin());
  end if;

  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'fare_category_settings' and policyname = 'fare_category_settings_read') then
    create policy "fare_category_settings_read"
    on public.fare_category_settings for select
    to authenticated
    using (active = true or public.is_admin());
  end if;

  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'fare_category_settings' and policyname = 'fare_category_settings_admin_write') then
    create policy "fare_category_settings_admin_write"
    on public.fare_category_settings for all
    to authenticated
    using (public.is_admin())
    with check (public.is_admin());
  end if;
end $$;

-- =====================================================
-- Estimativas por categoria
-- =====================================================

create or replace function public.calculate_ride_options_rpc(
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_city text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_estimate jsonb;
  v_options jsonb;
begin
  v_estimate := public.calculate_ride_estimate(
    p_pickup_lat,
    p_pickup_lng,
    p_destination_lat,
    p_destination_lng,
    p_city
  );

  select coalesce(jsonb_agg(jsonb_build_object(
    'code', vc.code,
    'name', vc.name,
    'description', vc.description,
    'icon', vc.icon,
    'sort_order', vc.sort_order,
    'distance_km', (v_estimate ->> 'distance_km')::numeric,
    'duration_min', (v_estimate ->> 'duration_min')::integer,
    'estimated_price', round(((v_estimate ->> 'estimated_price')::numeric * coalesce(fcs.rate_multiplier, 1.00))::numeric, 2),
    'minimum_fare', round(((v_estimate ->> 'minimum_fare')::numeric * coalesce(fcs.minimum_multiplier, 1.00))::numeric, 2),
    'rate_multiplier', coalesce(fcs.rate_multiplier, 1.00)
  ) order by vc.sort_order), '[]'::jsonb)
  into v_options
  from public.vehicle_categories vc
  left join public.fare_category_settings fcs on fcs.category_code = vc.code and fcs.active = true
  where vc.active = true;

  return jsonb_build_object(
    'base_estimate', v_estimate,
    'options', v_options
  );
end;
$$;

-- =====================================================
-- Matching robusto: cria ofertas mesmo quando o motorista ficou online depois da solicitação.
-- =====================================================

create or replace function public.create_nearby_driver_offers(
  p_ride_request_id uuid,
  p_limit integer default 12
)
returns integer
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_request public.ride_requests;
  v_pickup geography(Point, 4326);
  v_radius_km numeric := 10;
  v_driver record;
  v_count integer := 0;
begin
  select * into v_request
  from public.ride_requests rr
  where rr.id = p_ride_request_id
    and rr.status = 'searching'
  for update;

  if not found then
    return 0;
  end if;

  v_pickup := coalesce(
    v_request.pickup_location,
    st_setsrid(st_makepoint(v_request.pickup_lng, v_request.pickup_lat), 4326)::geography
  );

  select greatest(coalesce(fs.search_radius_km, 5), 10)
    into v_radius_km
  from public.fare_settings fs
  where fs.active = true
  order by fs.created_at desc
  limit 1;

  v_radius_km := coalesce(v_radius_km, 10);

  for v_driver in
    select
      d.id,
      round((st_distance(d.current_location, v_pickup) / 1000)::numeric, 2) as distance_km
    from public.drivers d
    where d.approval_status = 'approved'
      and d.is_online = true
      and d.current_location is not null
      -- Em teste/web a leitura de GPS pode demorar; 4 horas evita sumir oferta por timestamp stale.
      and coalesce(d.last_location_at, now()) > now() - interval '4 hours'
      and st_dwithin(d.current_location, v_pickup, v_radius_km * 1000)
      and not exists (
        select 1
        from public.rides r
        where r.driver_id = d.id
          and r.status in ('accepted', 'driver_arriving', 'in_progress')
      )
      and not exists (
        select 1
        from public.ride_offers ro
        where ro.ride_request_id = v_request.id
          and ro.driver_id = d.id
          and ro.status in ('pending', 'accepted')
      )
    order by d.current_location <-> v_pickup
    limit coalesce(p_limit, 12)
  loop
    insert into public.ride_offers (
      ride_request_id,
      driver_id,
      status,
      distance_to_pickup_km,
      sent_at
    ) values (
      v_request.id,
      v_driver.id,
      'pending',
      v_driver.distance_km,
      now()
    )
    on conflict (ride_request_id, driver_id) do nothing;

    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

-- Cliente força uma nova tentativa de busca para a corrida ativa.
create or replace function public.retry_search_drivers_for_my_active_ride_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_request public.ride_requests;
  v_ride public.rides;
  v_new_offers integer := 0;
  v_total_offers integer := 0;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_request
  from public.ride_requests rr
  where rr.client_id = v_user_id
    and rr.status = 'searching'
  order by rr.created_at desc
  limit 1;

  if not found then
    return jsonb_build_object('ride_request', null, 'ride', null, 'offers_count', 0, 'new_offers_count', 0);
  end if;

  v_new_offers := public.create_nearby_driver_offers(v_request.id, 12);

  select count(*)::integer into v_total_offers
  from public.ride_offers ro
  where ro.ride_request_id = v_request.id
    and ro.status = 'pending';

  select * into v_ride
  from public.rides r
  where r.ride_request_id = v_request.id
  order by r.created_at desc
  limit 1;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) end,
    'offers_count', coalesce(v_total_offers, 0),
    'new_offers_count', coalesce(v_new_offers, 0)
  );
end;
$$;

-- Motorista atualiza/recupera ofertas próximas existentes.
create or replace function public.refresh_driver_available_offers_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_radius_km numeric := 10;
  v_req record;
  v_created integer := 0;
  v_offers jsonb;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_driver
  from public.drivers d
  where d.user_id = v_user_id
  limit 1;

  if not found then
    raise exception 'Cadastro de motorista não encontrado.';
  end if;

  if v_driver.approval_status <> 'approved' then
    raise exception 'Motorista não aprovado.';
  end if;

  if v_driver.is_online is not true then
    return jsonb_build_object('offers', '[]'::jsonb, 'created_offers_count', 0, 'message', 'Motorista offline.');
  end if;

  if v_driver.current_location is null then
    return jsonb_build_object('offers', '[]'::jsonb, 'created_offers_count', 0, 'message', 'Envie sua localização para buscar chamadas próximas.');
  end if;

  select greatest(coalesce(fs.search_radius_km, 5), 10)
    into v_radius_km
  from public.fare_settings fs
  where fs.active = true
  order by fs.created_at desc
  limit 1;

  v_radius_km := coalesce(v_radius_km, 10);

  for v_req in
    select rr.id
    from public.ride_requests rr
    where rr.status = 'searching'
      and rr.created_at > now() - interval '2 hours'
      and coalesce(
        rr.pickup_location,
        st_setsrid(st_makepoint(rr.pickup_lng, rr.pickup_lat), 4326)::geography
      ) is not null
      and st_dwithin(
        coalesce(rr.pickup_location, st_setsrid(st_makepoint(rr.pickup_lng, rr.pickup_lat), 4326)::geography),
        v_driver.current_location,
        v_radius_km * 1000
      )
      and not exists (
        select 1 from public.rides r
        where r.driver_id = v_driver.id
          and r.status in ('accepted', 'driver_arriving', 'in_progress')
      )
    order by coalesce(rr.pickup_location, st_setsrid(st_makepoint(rr.pickup_lng, rr.pickup_lat), 4326)::geography) <-> v_driver.current_location
    limit 20
  loop
    v_created := v_created + public.create_nearby_driver_offers(v_req.id, 12);
  end loop;

  select coalesce(jsonb_agg(
    to_jsonb(ro) || jsonb_build_object('ride_requests', to_jsonb(rr))
    order by ro.sent_at desc
  ), '[]'::jsonb)
  into v_offers
  from public.ride_offers ro
  join public.ride_requests rr on rr.id = ro.ride_request_id
  where ro.driver_id = v_driver.id
    and ro.status = 'pending'
    and rr.status = 'searching'
  limit 10;

  return jsonb_build_object(
    'offers', coalesce(v_offers, '[]'::jsonb),
    'created_offers_count', coalesce(v_created, 0),
    'driver', to_jsonb(v_driver)
  );
end;
$$;

-- set online agora já reprocessa corridas próximas existentes.
create or replace function public.set_driver_online(p_status boolean)
returns public.drivers
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_driver public.drivers;
begin
  if not public.is_driver_approved() then
    raise exception 'Motorista não aprovado para ficar online.';
  end if;

  update public.drivers
     set is_online = p_status,
         last_location_at = case when p_status then coalesce(last_location_at, now()) else last_location_at end,
         updated_at = now()
   where user_id = auth.uid()
   returning * into v_driver;

  if p_status is true and v_driver.current_location is not null then
    perform public.refresh_driver_available_offers_rpc();
  end if;

  return v_driver;
end;
$$;

-- update location agora também tenta gerar ofertas se o motorista estiver online.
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
  elsif v_driver.is_online is true then
    v_refresh := public.refresh_driver_available_offers_rpc();
  end if;

  return jsonb_build_object('driver', to_jsonb(v_driver), 'active_ride', to_jsonb(v_ride), 'matching', v_refresh);
end;
$$;

-- Recria request_ride_rpc com categoria + matching robusto.
drop function if exists public.request_ride_rpc(text, double precision, double precision, text, double precision, double precision, text, text);
drop function if exists public.request_ride_rpc(text, double precision, double precision, text, double precision, double precision, text, text, text);

create or replace function public.request_ride_rpc(
  p_pickup_address text,
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_address text,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_payment_method text default 'cash',
  p_city text default null,
  p_vehicle_category text default 'x_compact'
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile public.profiles;
  v_estimate jsonb;
  v_pickup geography(Point, 4326);
  v_destination geography(Point, 4326);
  v_request public.ride_requests;
  v_multiplier numeric := 1.00;
  v_min_multiplier numeric := 1.00;
  v_price numeric(12,2);
  v_minimum numeric(12,2);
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

  select coalesce(fcs.rate_multiplier, 1.00), coalesce(fcs.minimum_multiplier, 1.00)
    into v_multiplier, v_min_multiplier
  from public.fare_category_settings fcs
  where fcs.category_code = coalesce(nullif(p_vehicle_category, ''), 'x_compact')
    and fcs.active = true
  limit 1;

  v_multiplier := coalesce(v_multiplier, 1.00);
  v_min_multiplier := coalesce(v_min_multiplier, 1.00);

  v_pickup := st_setsrid(st_makepoint(p_pickup_lng, p_pickup_lat), 4326)::geography;
  v_destination := st_setsrid(st_makepoint(p_destination_lng, p_destination_lat), 4326)::geography;
  v_estimate := public.calculate_ride_estimate(p_pickup_lat, p_pickup_lng, p_destination_lat, p_destination_lng, p_city);

  v_minimum := round(((v_estimate ->> 'minimum_fare')::numeric * v_min_multiplier)::numeric, 2);
  v_price := greatest(v_minimum, round(((v_estimate ->> 'estimated_price')::numeric * v_multiplier)::numeric, 2));
  v_estimate := jsonb_set(v_estimate, '{estimated_price}', to_jsonb(v_price), true);
  v_estimate := jsonb_set(v_estimate, '{minimum_fare}', to_jsonb(v_minimum), true);
  v_estimate := jsonb_set(v_estimate, '{vehicle_category}', to_jsonb(coalesce(nullif(p_vehicle_category, ''), 'x_compact')), true);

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
    vehicle_category,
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
    v_price,
    coalesce(p_payment_method, 'cash'),
    coalesce(nullif(p_vehicle_category, ''), 'x_compact'),
    'searching'
  ) returning * into v_request;

  v_offers_count := public.create_nearby_driver_offers(v_request.id, 12);

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'estimate', v_estimate,
    'offers_count', coalesce(v_offers_count, 0)
  );
end;
$$;

-- Mantém a ride com categoria ao aceitar.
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
    vehicle_category,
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
    v_request.vehicle_category,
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

grant execute on function public.calculate_ride_options_rpc(double precision, double precision, double precision, double precision, text) to authenticated;
grant execute on function public.create_nearby_driver_offers(uuid, integer) to authenticated;
grant execute on function public.retry_search_drivers_for_my_active_ride_rpc() to authenticated;
grant execute on function public.refresh_driver_available_offers_rpc() to authenticated;
grant execute on function public.request_ride_rpc(text, double precision, double precision, text, double precision, double precision, text, text, text) to authenticated;
grant execute on function public.accept_ride_rpc(uuid) to authenticated;
grant execute on function public.update_driver_location_rpc(double precision, double precision) to authenticated;
grant execute on function public.set_driver_online(boolean) to authenticated;

notify pgrst, 'reload schema';
