-- Uber Clone MVP - Etapa 5
-- Correção definitiva do matching + inbox do motorista + diagnóstico de operação.
-- Objetivo: não depender só de Realtime. O motorista passa a consultar/puxar chamadas ativamente.

create extension if not exists pgcrypto;
create extension if not exists postgis;

alter table public.ride_offers
  add column if not exists distance_to_pickup_km numeric(10,2);

alter table public.ride_requests
  add column if not exists search_started_at timestamptz,
  add column if not exists search_expires_at timestamptz,
  add column if not exists search_radius_km numeric(10,2) not null default 5;

create index if not exists idx_drivers_online_approved
on public.drivers(is_online, approval_status, last_location_at desc);

create index if not exists idx_ride_requests_searching
on public.ride_requests(status, search_expires_at, created_at desc);

create index if not exists idx_ride_offers_driver_pending
on public.ride_offers(driver_id, status, sent_at desc);

-- Garante PostGIS/Realtime no projeto remoto.
do $$
begin
  begin
    alter publication supabase_realtime add table public.ride_requests;
  exception when duplicate_object then null; when undefined_object then null;
  end;
  begin
    alter publication supabase_realtime add table public.ride_offers;
  exception when duplicate_object then null; when undefined_object then null;
  end;
  begin
    alter publication supabase_realtime add table public.rides;
  exception when duplicate_object then null; when undefined_object then null;
  end;
  begin
    alter publication supabase_realtime add table public.drivers;
  exception when duplicate_object then null; when undefined_object then null;
  end;
end $$;

-- Raio: 5 minutos de busca, expandindo 5 km por minuto até 30 km.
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

-- Função interna: cria/reabre oferta para um motorista específico.
create or replace function public.upsert_driver_offer_for_request(
  p_driver_id uuid,
  p_ride_request_id uuid
)
returns integer
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_driver public.drivers;
  v_request public.ride_requests;
  v_driver_location geography(Point, 4326);
  v_pickup geography(Point, 4326);
  v_distance numeric(10,2);
  v_row_count integer := 0;
begin
  select * into v_driver
  from public.drivers
  where id = p_driver_id
    and approval_status = 'approved'
    and is_online = true
  limit 1;

  if not found then
    return 0;
  end if;

  select * into v_request
  from public.ride_requests
  where id = p_ride_request_id
    and status = 'searching'
    and coalesce(search_expires_at, coalesce(search_started_at, created_at) + interval '5 minutes') > now()
  limit 1;

  if not found then
    return 0;
  end if;

  v_driver_location := coalesce(
    v_driver.current_location,
    case when v_driver.current_lat is not null and v_driver.current_lng is not null
      then st_setsrid(st_makepoint(v_driver.current_lng, v_driver.current_lat), 4326)::geography
      else null
    end
  );

  v_pickup := coalesce(
    v_request.pickup_location,
    case when v_request.pickup_lat is not null and v_request.pickup_lng is not null
      then st_setsrid(st_makepoint(v_request.pickup_lng, v_request.pickup_lat), 4326)::geography
      else null
    end
  );

  if v_driver_location is not null and v_pickup is not null then
    v_distance := round((st_distance(v_driver_location, v_pickup) / 1000)::numeric, 2);
  else
    v_distance := null;
  end if;

  insert into public.ride_offers (
    ride_request_id,
    driver_id,
    status,
    distance_to_pickup_km,
    sent_at,
    responded_at
  ) values (
    p_ride_request_id,
    p_driver_id,
    'pending',
    v_distance,
    now(),
    null
  )
  on conflict (ride_request_id, driver_id) do update
    set status = case
          when public.ride_offers.status = 'accepted' then public.ride_offers.status
          else 'pending'
        end,
        distance_to_pickup_km = excluded.distance_to_pickup_km,
        sent_at = now(),
        responded_at = null
    where public.ride_offers.status <> 'accepted';

  get diagnostics v_row_count = row_count;
  return coalesce(v_row_count, 0);
end;
$$;

-- Matching global usado pelo cliente ao solicitar/reprocessar busca.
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
  v_created integer := 0;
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

    update public.ride_offers
       set status = 'expired', responded_at = now()
     where ride_request_id = v_request.id
       and status = 'pending';
    return 0;
  end if;

  v_pickup := coalesce(
    v_request.pickup_location,
    case when v_request.pickup_lat is not null and v_request.pickup_lng is not null
      then st_setsrid(st_makepoint(v_request.pickup_lng, v_request.pickup_lat), 4326)::geography
      else null
    end
  );

  if v_pickup is null then
    return 0;
  end if;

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
      coalesce(
        d.current_location,
        case when d.current_lat is not null and d.current_lng is not null
          then st_setsrid(st_makepoint(d.current_lng, d.current_lat), 4326)::geography
          else null
        end
      ) as driver_location,
      coalesce(d.document_number, '') = 'TESTE' as is_test_driver
    from public.drivers d
    where d.approval_status = 'approved'
      and d.is_online = true
      and coalesce(d.last_location_at, now()) > now() - interval '24 hours'
      and not exists (
        select 1
        from public.rides r
        where r.driver_id = d.id
          and r.status in ('accepted', 'driver_arriving', 'in_progress')
      )
  loop
    if v_driver.driver_location is not null and st_dwithin(v_driver.driver_location, v_pickup, v_radius_km * 1000) then
      v_count := v_count + public.upsert_driver_offer_for_request(v_driver.id, v_request.id);
    end if;
  end loop;

  -- Fallback exclusivo do modo teste: se nenhum motorista entrou pelo raio, envia para o motorista teste online mais recente.
  if v_count = 0 then
    for v_driver in
      select d.id
      from public.drivers d
      where d.approval_status = 'approved'
        and d.is_online = true
        and coalesce(d.document_number, '') = 'TESTE'
        and not exists (
          select 1 from public.rides r
          where r.driver_id = d.id
            and r.status in ('accepted', 'driver_arriving', 'in_progress')
        )
      order by d.last_location_at desc nulls last, d.updated_at desc
      limit 1
    loop
      v_created := public.upsert_driver_offer_for_request(v_driver.id, v_request.id);
      v_count := v_count + coalesce(v_created, 0);
    end loop;
  end if;

  return v_count;
end;
$$;

-- Motorista puxa chamadas ativamente. Esta função é a principal fonte da tela do motorista.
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
  v_total_created integer := 0;
  v_offers jsonb := '[]'::jsonb;
  v_message text := 'Buscando chamadas próximas.';
  v_radius_km numeric;
  v_spatial_matches integer := 0;
  v_test_fallback_used boolean := false;
  v_default_lat double precision := -23.561684;
  v_default_lng double precision := -46.655981;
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
    return jsonb_build_object(
      'offers', '[]'::jsonb,
      'created_offers_count', 0,
      'pending_offers_count', 0,
      'message', 'Motorista offline.',
      'driver', to_jsonb(v_driver)
    );
  end if;

  -- Para web/teste: se ainda não houver GPS, define o ponto padrão usado pelo app cliente.
  if v_driver.current_location is null and (v_driver.current_lat is null or v_driver.current_lng is null) then
    update public.drivers
       set current_lat = v_default_lat,
           current_lng = v_default_lng,
           current_location = st_setsrid(st_makepoint(v_default_lng, v_default_lat), 4326)::geography,
           last_location_at = now(),
           updated_at = now()
     where id = v_driver.id
     returning * into v_driver;
  end if;

  v_driver_location := coalesce(
    v_driver.current_location,
    case when v_driver.current_lat is not null and v_driver.current_lng is not null
      then st_setsrid(st_makepoint(v_driver.current_lng, v_driver.current_lat), 4326)::geography
      else null
    end
  );

  if v_driver_location is null then
    return jsonb_build_object(
      'offers', '[]'::jsonb,
      'created_offers_count', 0,
      'pending_offers_count', 0,
      'message', 'Localização do motorista indisponível.',
      'driver', to_jsonb(v_driver)
    );
  end if;

  -- 1) Procura corridas dentro do raio expandido.
  for v_req in
    select
      rr.id,
      public.ride_search_radius_km(coalesce(rr.search_started_at, rr.created_at)) as radius_km,
      coalesce(
        rr.pickup_location,
        case when rr.pickup_lat is not null and rr.pickup_lng is not null
          then st_setsrid(st_makepoint(rr.pickup_lng, rr.pickup_lat), 4326)::geography
          else null
        end
      ) as pickup_location
    from public.ride_requests rr
    where rr.status = 'searching'
      and rr.created_at > now() - interval '2 hours'
      and coalesce(rr.search_expires_at, coalesce(rr.search_started_at, rr.created_at) + interval '5 minutes') > now()
      and not exists (
        select 1 from public.rides r
        where r.driver_id = v_driver.id
          and r.status in ('accepted', 'driver_arriving', 'in_progress')
      )
    order by rr.created_at desc
    limit 50
  loop
    if v_req.pickup_location is not null then
      v_radius_km := coalesce(v_req.radius_km, 5);
      if st_dwithin(v_req.pickup_location, v_driver_location, v_radius_km * 1000) then
        v_spatial_matches := v_spatial_matches + 1;
        v_created := public.upsert_driver_offer_for_request(v_driver.id, v_req.id);
        v_total_created := v_total_created + coalesce(v_created, 0);
      end if;
    end if;
  end loop;

  -- 2) Fallback de modo teste: se ainda não apareceu, força a corrida searching mais recente para esse motorista teste.
  if v_spatial_matches = 0 and coalesce(v_driver.document_number, '') = 'TESTE' then
    for v_req in
      select rr.id
      from public.ride_requests rr
      where rr.status = 'searching'
        and rr.created_at > now() - interval '2 hours'
        and coalesce(rr.search_expires_at, coalesce(rr.search_started_at, rr.created_at) + interval '5 minutes') > now()
        and not exists (
          select 1 from public.rides r
          where r.driver_id = v_driver.id
            and r.status in ('accepted', 'driver_arriving', 'in_progress')
        )
      order by rr.created_at desc
      limit 1
    loop
      v_created := public.upsert_driver_offer_for_request(v_driver.id, v_req.id);
      v_total_created := v_total_created + coalesce(v_created, 0);
      v_test_fallback_used := true;
    end loop;
  end if;

  select coalesce(jsonb_agg(
    to_jsonb(ro) || jsonb_build_object(
      'ride_requests', to_jsonb(rr),
      'search_meta', public.ride_search_meta_json(rr.search_started_at, rr.search_expires_at)
    )
    order by ro.sent_at desc
  ), '[]'::jsonb)
  into v_offers
  from public.ride_offers ro
  join public.ride_requests rr on rr.id = ro.ride_request_id
  where ro.driver_id = v_driver.id
    and ro.status = 'pending'
    and rr.status = 'searching'
    and coalesce(rr.search_expires_at, coalesce(rr.search_started_at, rr.created_at) + interval '5 minutes') > now();

  if jsonb_array_length(coalesce(v_offers, '[]'::jsonb)) > 0 then
    v_message := 'Chamada encontrada para este motorista.';
  elsif v_test_fallback_used then
    v_message := 'Fallback de teste executado, mas nenhuma chamada ficou pendente.';
  elsif v_spatial_matches = 0 then
    v_message := 'Nenhuma chamada dentro do raio atual. O app verifica automaticamente.';
  end if;

  return jsonb_build_object(
    'offers', coalesce(v_offers, '[]'::jsonb),
    'created_offers_count', coalesce(v_total_created, 0),
    'pending_offers_count', jsonb_array_length(coalesce(v_offers, '[]'::jsonb)),
    'spatial_matches_count', coalesce(v_spatial_matches, 0),
    'dev_fallback_used', v_test_fallback_used,
    'message', v_message,
    'driver', to_jsonb(v_driver)
  );
end;
$$;

-- set online também puxa chamadas imediatamente.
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

  if p_status is true then
    perform public.refresh_driver_available_offers_rpc();
  end if;

  return v_driver;
end;
$$;

-- Atualizar localização também reprocessa chamadas.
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

  select * into v_driver from public.drivers where user_id = v_user_id limit 1;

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

  return jsonb_build_object('driver', to_jsonb(v_driver), 'active_ride', case when v_ride.id is null then null else to_jsonb(v_ride) end, 'matching', v_refresh);
end;
$$;

-- Restaura corrida ativa do motorista em caso de refresh/reabertura do app.
create or replace function public.get_driver_active_ride_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_ride public.rides;
  v_offer public.ride_offers;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  limit 1;

  if not found then
    return jsonb_build_object('driver', null, 'ride', null, 'offer', null);
  end if;

  select * into v_ride
  from public.rides
  where driver_id = v_driver.id
    and status in ('accepted', 'driver_arriving', 'in_progress')
  order by created_at desc
  limit 1;

  select * into v_offer
  from public.ride_offers
  where driver_id = v_driver.id
    and status = 'pending'
  order by sent_at desc
  limit 1;

  return jsonb_build_object(
    'driver', to_jsonb(v_driver),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) end,
    'offer', case when v_offer.id is null then null else to_jsonb(v_offer) end
  );
end;
$$;

-- Diagnóstico para testar no SQL Editor e no app.
create or replace function public.matching_diagnostics_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_online_drivers integer := 0;
  v_searching_rides integer := 0;
  v_pending_for_driver integer := 0;
  v_recent_searching jsonb := '[]'::jsonb;
  v_refresh jsonb := null;
begin
  select count(*)::integer into v_online_drivers
  from public.drivers
  where approval_status = 'approved'
    and is_online = true;

  select count(*)::integer into v_searching_rides
  from public.ride_requests
  where status = 'searching'
    and coalesce(search_expires_at, coalesce(search_started_at, created_at) + interval '5 minutes') > now();

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  limit 1;

  if found then
    v_refresh := public.refresh_driver_available_offers_rpc();
    select count(*)::integer into v_pending_for_driver
    from public.ride_offers ro
    join public.ride_requests rr on rr.id = ro.ride_request_id
    where ro.driver_id = v_driver.id
      and ro.status = 'pending'
      and rr.status = 'searching';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', rr.id,
    'status', rr.status,
    'pickup_address', rr.pickup_address,
    'destination_address', rr.destination_address,
    'search_radius_km', public.ride_search_radius_km(coalesce(rr.search_started_at, rr.created_at)),
    'created_at', rr.created_at
  ) order by rr.created_at desc), '[]'::jsonb)
  into v_recent_searching
  from public.ride_requests rr
  where rr.status = 'searching'
  limit 5;

  return jsonb_build_object(
    'current_driver', case when v_driver.id is null then null else to_jsonb(v_driver) end,
    'online_approved_drivers', v_online_drivers,
    'active_searching_rides', v_searching_rides,
    'pending_offers_for_current_driver', v_pending_for_driver,
    'recent_searching_rides', v_recent_searching,
    'refresh_result', v_refresh
  );
end;
$$;

-- Cliente: retry também usa o matching novo.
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
  v_meta jsonb := '{}'::jsonb;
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

  if v_request.status = 'searching' then
    v_meta := public.ride_search_meta_json(v_request.search_started_at, v_request.search_expires_at);
  end if;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) end,
    'offers_count', coalesce(v_total_offers, 0),
    'new_offers_count', coalesce(v_new_offers, 0)
  ) || v_meta;
end;
$$;

grant execute on function public.ride_search_radius_km(timestamptz) to authenticated;
grant execute on function public.ride_search_meta_json(timestamptz, timestamptz) to authenticated;
grant execute on function public.upsert_driver_offer_for_request(uuid, uuid) to authenticated;
grant execute on function public.create_nearby_driver_offers(uuid, integer) to authenticated;
grant execute on function public.refresh_driver_available_offers_rpc() to authenticated;
grant execute on function public.set_driver_online(boolean) to authenticated;
grant execute on function public.update_driver_location_rpc(double precision, double precision) to authenticated;
grant execute on function public.get_driver_active_ride_rpc() to authenticated;
grant execute on function public.matching_diagnostics_rpc() to authenticated;
grant execute on function public.retry_search_drivers_for_my_active_ride_rpc() to authenticated;

notify pgrst, 'reload schema';
