-- Uber Clone MVP - Hotfix/Etapa 4.1
-- Busca de motorista por 5 minutos com expansão de raio a cada 1 minuto.
-- Também deixa o matching mais tolerante para modo teste/web.

create extension if not exists pgcrypto;
create extension if not exists postgis;

alter table public.ride_requests
  add column if not exists search_started_at timestamptz,
  add column if not exists search_expires_at timestamptz,
  add column if not exists search_radius_km numeric(10,2) not null default 5;

alter table public.ride_requests
  alter column search_radius_km set default 5;

create index if not exists idx_ride_requests_status_search_started
on public.ride_requests(status, search_started_at desc);

-- Raio: começa em 5 km e expande +5 km por minuto até o limite de 30 km.
create or replace function public.ride_search_radius_km(p_started_at timestamptz)
returns numeric
language sql
stable
as $$
  select least(
    30,
    greatest(
      5,
      5 + (floor(greatest(0, extract(epoch from (now() - coalesce(p_started_at, now())))) / 60)::integer * 5)
    )
  )::numeric;
$$;

-- Retorna metadados de loading para o front-end.
create or replace function public.ride_search_meta_json(
  p_started_at timestamptz,
  p_expires_at timestamptz
)
returns jsonb
language plpgsql
stable
as $$
declare
  v_started timestamptz := coalesce(p_started_at, now());
  v_expires timestamptz := coalesce(p_expires_at, coalesce(p_started_at, now()) + interval '5 minutes');
  v_elapsed integer;
  v_remaining integer;
  v_radius numeric;
begin
  v_elapsed := greatest(0, floor(extract(epoch from (now() - v_started)))::integer);
  v_remaining := greatest(0, floor(extract(epoch from (v_expires - now())))::integer);
  v_radius := public.ride_search_radius_km(v_started);

  return jsonb_build_object(
    'search_started_at', v_started,
    'search_expires_at', v_expires,
    'search_elapsed_seconds', v_elapsed,
    'search_remaining_seconds', v_remaining,
    'search_radius_km', v_radius
  );
end;
$$;

-- Matching robusto.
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
  v_radius_km numeric := 5;
  v_driver record;
  v_count integer := 0;
  v_inserted integer := 0;
  v_started timestamptz;
  v_expires timestamptz;
begin
  select * into v_request
  from public.ride_requests rr
  where rr.id = p_ride_request_id
    and rr.status = 'searching'
  for update;

  if not found then
    return 0;
  end if;

  v_started := coalesce(v_request.search_started_at, v_request.created_at, now());
  v_expires := coalesce(v_request.search_expires_at, v_started + interval '5 minutes');

  if now() >= v_expires then
    update public.ride_requests
       set status = 'expired',
           search_radius_km = public.ride_search_radius_km(v_started),
           updated_at = now()
     where id = v_request.id
       and status = 'searching';
    return 0;
  end if;

  v_pickup := coalesce(
    v_request.pickup_location,
    st_setsrid(st_makepoint(v_request.pickup_lng, v_request.pickup_lat), 4326)::geography
  );

  v_radius_km := public.ride_search_radius_km(v_started);

  update public.ride_requests
     set search_started_at = v_started,
         search_expires_at = v_expires,
         search_radius_km = v_radius_km,
         updated_at = now()
   where id = v_request.id;

  for v_driver in
    select
      d.id,
      round((st_distance(dl.location, v_pickup) / 1000)::numeric, 2) as distance_km
    from public.drivers d
    cross join lateral (
      select coalesce(
        d.current_location,
        st_setsrid(st_makepoint(d.current_lng, d.current_lat), 4326)::geography
      ) as location
    ) dl
    where d.approval_status = 'approved'
      and d.is_online = true
      and dl.location is not null
      -- Em modo teste/web, mantemos uma janela maior para não perder motorista por timestamp stale.
      and coalesce(d.last_location_at, now()) > now() - interval '24 hours'
      and st_dwithin(dl.location, v_pickup, v_radius_km * 1000)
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
          and ro.status in ('pending', 'accepted', 'rejected')
      )
    order by dl.location <-> v_pickup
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

    get diagnostics v_inserted = row_count;
    v_count := v_count + coalesce(v_inserted, 0);
  end loop;

  return v_count;
end;
$$;

-- Cliente força uma nova tentativa da corrida ativa e recebe dados para o loading.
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
  v_meta jsonb;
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

  select * into v_request
  from public.ride_requests rr
  where rr.id = v_request.id;

  select count(*)::integer into v_total_offers
  from public.ride_offers ro
  where ro.ride_request_id = v_request.id
    and ro.status = 'pending';

  select * into v_ride
  from public.rides r
  where r.ride_request_id = v_request.id
  order by r.created_at desc
  limit 1;

  v_meta := public.ride_search_meta_json(v_request.search_started_at, v_request.search_expires_at);

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) end,
    'offers_count', coalesce(v_total_offers, 0),
    'new_offers_count', coalesce(v_new_offers, 0)
  ) || v_meta;
end;
$$;

create or replace function public.expire_my_active_ride_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_request public.ride_requests;
  v_meta jsonb;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_request
  from public.ride_requests rr
  where rr.client_id = v_user_id
    and rr.status = 'searching'
  order by rr.created_at desc
  limit 1
  for update;

  if not found then
    return jsonb_build_object('ride_request', null);
  end if;

  update public.ride_requests
     set status = 'expired',
         search_radius_km = public.ride_search_radius_km(coalesce(search_started_at, created_at)),
         updated_at = now()
   where id = v_request.id
   returning * into v_request;

  update public.ride_offers
     set status = 'expired',
         responded_at = now()
   where ride_request_id = v_request.id
     and status = 'pending';

  v_meta := public.ride_search_meta_json(v_request.search_started_at, v_request.search_expires_at);

  return jsonb_build_object('ride_request', to_jsonb(v_request)) || v_meta;
end;
$$;

-- Restauração da corrida ativa com metadados da busca.
create or replace function public.get_my_active_ride_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_request public.ride_requests;
  v_ride public.rides;
  v_offers_count integer := 0;
  v_meta jsonb := '{}'::jsonb;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_request
  from public.ride_requests rr
  where rr.client_id = v_user_id
    and rr.status in ('searching', 'accepted', 'driver_arriving', 'in_progress')
  order by rr.created_at desc
  limit 1;

  if not found then
    return jsonb_build_object('ride_request', null, 'ride', null, 'offers_count', 0);
  end if;

  if v_request.status = 'searching' then
    perform public.create_nearby_driver_offers(v_request.id, 12);
    select * into v_request from public.ride_requests where id = v_request.id;
  end if;

  select * into v_ride
  from public.rides r
  where r.ride_request_id = v_request.id
  order by r.created_at desc
  limit 1;

  select count(*)::integer into v_offers_count
  from public.ride_offers ro
  where ro.ride_request_id = v_request.id
    and ro.status = 'pending';

  if v_request.status = 'searching' then
    v_meta := public.ride_search_meta_json(v_request.search_started_at, v_request.search_expires_at);
  end if;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) end,
    'offers_count', coalesce(v_offers_count, 0)
  ) || v_meta;
end;
$$;

-- Motorista atualiza/recupera ofertas próximas existentes usando o raio atual da corrida.
create or replace function public.refresh_driver_available_offers_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_driver_location geography(Point, 4326);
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

  v_driver_location := coalesce(
    v_driver.current_location,
    st_setsrid(st_makepoint(v_driver.current_lng, v_driver.current_lat), 4326)::geography
  );

  if v_driver_location is null then
    return jsonb_build_object('offers', '[]'::jsonb, 'created_offers_count', 0, 'message', 'Envie sua localização para buscar chamadas próximas.');
  end if;

  for v_req in
    select rr.id
    from public.ride_requests rr
    cross join lateral (
      select coalesce(
        rr.pickup_location,
        st_setsrid(st_makepoint(rr.pickup_lng, rr.pickup_lat), 4326)::geography
      ) as pickup_location
    ) rp
    where rr.status = 'searching'
      and rr.created_at > now() - interval '2 hours'
      and coalesce(rr.search_expires_at, coalesce(rr.search_started_at, rr.created_at) + interval '5 minutes') > now()
      and rp.pickup_location is not null
      and st_dwithin(
        rp.pickup_location,
        v_driver_location,
        public.ride_search_radius_km(coalesce(rr.search_started_at, rr.created_at)) * 1000
      )
      and not exists (
        select 1 from public.rides r
        where r.driver_id = v_driver.id
          and r.status in ('accepted', 'driver_arriving', 'in_progress')
      )
    order by rp.pickup_location <-> v_driver_location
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

-- set online: no modo teste, se não houver localização ainda, usa a Paulista como ponto provisório.
create or replace function public.set_driver_online(p_status boolean)
returns public.drivers
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_driver public.drivers;
  v_default_lat double precision := -23.561684;
  v_default_lng double precision := -46.655981;
begin
  if not public.is_driver_approved() then
    raise exception 'Motorista não aprovado para ficar online.';
  end if;

  update public.drivers
     set is_online = p_status,
         current_lat = case when p_status and current_lat is null then v_default_lat else current_lat end,
         current_lng = case when p_status and current_lng is null then v_default_lng else current_lng end,
         current_location = case
           when p_status and current_location is null then st_setsrid(st_makepoint(coalesce(current_lng, v_default_lng), coalesce(current_lat, v_default_lat)), 4326)::geography
           else current_location
         end,
         last_location_at = case when p_status then now() else last_location_at end,
         updated_at = now()
   where user_id = auth.uid()
   returning * into v_driver;

  if p_status is true and v_driver.current_location is not null then
    perform public.refresh_driver_available_offers_rpc();
  end if;

  return v_driver;
end;
$$;

-- Dev approve também garante um ponto inicial de teste.
create or replace function public.dev_approve_current_driver_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile public.profiles;
  v_driver public.drivers;
  v_vehicle public.vehicles;
  v_default_lat double precision := -23.561684;
  v_default_lng double precision := -46.655981;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_profile from public.profiles where id = v_user_id;

  if not found then
    insert into public.profiles (id, name, role, status)
    values (v_user_id, 'Motorista teste', 'driver', 'active')
    returning * into v_profile;
  else
    update public.profiles
       set role = case when role = 'admin' then role else 'driver' end,
           status = 'active',
           updated_at = now()
     where id = v_user_id
     returning * into v_profile;
  end if;

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  limit 1;

  if not found then
    insert into public.drivers (
      id,
      user_id,
      document_number,
      approval_status,
      is_online,
      current_lat,
      current_lng,
      current_location,
      last_location_at,
      rating,
      total_trips
    ) values (
      gen_random_uuid(),
      v_user_id,
      'TESTE',
      'approved',
      false,
      v_default_lat,
      v_default_lng,
      st_setsrid(st_makepoint(v_default_lng, v_default_lat), 4326)::geography,
      now(),
      5,
      0
    )
    returning * into v_driver;
  else
    update public.drivers
       set approval_status = 'approved',
           current_lat = coalesce(current_lat, v_default_lat),
           current_lng = coalesce(current_lng, v_default_lng),
           current_location = coalesce(current_location, st_setsrid(st_makepoint(coalesce(current_lng, v_default_lng), coalesce(current_lat, v_default_lat)), 4326)::geography),
           last_location_at = now(),
           updated_at = now()
     where id = v_driver.id
     returning * into v_driver;
  end if;

  select * into v_vehicle
  from public.vehicles
  where driver_id = v_driver.id
  order by created_at desc
  limit 1;

  if not found then
    insert into public.vehicles (
      id,
      driver_id,
      brand,
      model,
      year,
      color,
      plate,
      category,
      status
    ) values (
      gen_random_uuid(),
      v_driver.id,
      'Honda',
      'City',
      extract(year from now())::integer,
      'Prata',
      'TEST-1234',
      'X Compact',
      'approved'
    )
    returning * into v_vehicle;
  end if;

  return jsonb_build_object(
    'profile', to_jsonb(v_profile),
    'driver', to_jsonb(v_driver),
    'vehicle', to_jsonb(v_vehicle)
  );
end;
$$;

-- Recria request_ride_rpc com search_started/search_expires.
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
  v_started timestamptz := now();
  v_expires timestamptz := now() + interval '5 minutes';
  v_meta jsonb;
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
    search_started_at,
    search_expires_at,
    search_radius_km,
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
    v_started,
    v_expires,
    5,
    'searching'
  ) returning * into v_request;

  v_offers_count := public.create_nearby_driver_offers(v_request.id, 12);
  select * into v_request from public.ride_requests where id = v_request.id;
  v_meta := public.ride_search_meta_json(v_request.search_started_at, v_request.search_expires_at);

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'estimate', v_estimate,
    'offers_count', coalesce(v_offers_count, 0)
  ) || v_meta;
end;
$$;

grant execute on function public.ride_search_radius_km(timestamptz) to authenticated;
grant execute on function public.ride_search_meta_json(timestamptz, timestamptz) to authenticated;
grant execute on function public.create_nearby_driver_offers(uuid, integer) to authenticated;
grant execute on function public.retry_search_drivers_for_my_active_ride_rpc() to authenticated;
grant execute on function public.expire_my_active_ride_rpc() to authenticated;
grant execute on function public.refresh_driver_available_offers_rpc() to authenticated;
grant execute on function public.get_my_active_ride_rpc() to authenticated;
grant execute on function public.dev_approve_current_driver_rpc() to authenticated;
grant execute on function public.set_driver_online(boolean) to authenticated;
grant execute on function public.request_ride_rpc(text, double precision, double precision, text, double precision, double precision, text, text, text) to authenticated;

notify pgrst, 'reload schema';
