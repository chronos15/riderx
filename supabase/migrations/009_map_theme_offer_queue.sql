-- Uber Clone MVP - Etapa 6.1
-- Correção de mapa/rota visual e fila de ofertas do motorista.
-- Back-end: oferta visível por 15 segundos, pausa automática e fila por prioridade.

create extension if not exists pgcrypto;
create extension if not exists postgis;

alter table public.ride_offers
  add column if not exists distance_to_pickup_km numeric(10,2),
  add column if not exists snoozed_until timestamptz,
  add column if not exists offer_attempts integer not null default 0,
  add column if not exists priority_score numeric(12,4) not null default 0,
  add column if not exists visible_duration_seconds integer not null default 15;

create index if not exists idx_ride_offers_driver_queue
on public.ride_offers(driver_id, status, snoozed_until, priority_score desc, sent_at desc);

create index if not exists idx_ride_requests_search_queue
on public.ride_requests(status, search_expires_at, created_at desc);

-- Cria ou reativa oferta para um motorista, preservando pausa temporária.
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
  v_priority numeric(12,4) := 0;
  v_existing_attempts integer := 0;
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

  select coalesce(offer_attempts, 0) into v_existing_attempts
  from public.ride_offers
  where ride_request_id = p_ride_request_id
    and driver_id = p_driver_id
  limit 1;

  v_priority :=
    greatest(0, 200 - coalesce(v_distance, 80) * 4)
    + least(60, greatest(0, extract(epoch from (now() - coalesce(v_request.search_started_at, v_request.created_at, now())))) / 5)
    + coalesce(v_driver.rating, 0) * 2
    - coalesce(v_existing_attempts, 0) * 18;

  insert into public.ride_offers (
    ride_request_id,
    driver_id,
    status,
    distance_to_pickup_km,
    sent_at,
    responded_at,
    snoozed_until,
    offer_attempts,
    priority_score,
    visible_duration_seconds
  ) values (
    p_ride_request_id,
    p_driver_id,
    'pending',
    v_distance,
    now(),
    null,
    null,
    0,
    v_priority,
    15
  )
  on conflict (ride_request_id, driver_id) do update
    set status = case
          when public.ride_offers.status = 'accepted' then public.ride_offers.status
          when public.ride_offers.status = 'rejected' then public.ride_offers.status
          else 'pending'
        end,
        distance_to_pickup_km = excluded.distance_to_pickup_km,
        priority_score = excluded.priority_score,
        visible_duration_seconds = 15,
        sent_at = case
          when public.ride_offers.status in ('expired', 'cancelled') then now()
          else public.ride_offers.sent_at
        end,
        responded_at = case
          when public.ride_offers.status in ('expired', 'cancelled') then null
          else public.ride_offers.responded_at
        end
    where public.ride_offers.status <> 'accepted';

  get diagnostics v_row_count = row_count;
  return coalesce(v_row_count, 0);
end;
$$;

-- Matching global usado pelo cliente. Agora cria uma fila mais estável e diversificada.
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
      d.rating,
      coalesce(
        d.current_location,
        case when d.current_lat is not null and d.current_lng is not null
          then st_setsrid(st_makepoint(d.current_lng, d.current_lat), 4326)::geography
          else null
        end
      ) as driver_location
    from public.drivers d
    where d.approval_status = 'approved'
      and d.is_online = true
      and coalesce(d.last_location_at, now()) > now() - interval '24 hours'
      and not exists (
        select 1 from public.rides r
        where r.driver_id = d.id
          and r.status in ('accepted', 'driver_arriving', 'in_progress')
      )
  loop
    if v_driver.driver_location is not null and st_dwithin(v_driver.driver_location, v_pickup, v_radius_km * 1000) then
      v_count := v_count + public.upsert_driver_offer_for_request(v_driver.id, v_request.id);
    end if;
  end loop;

  -- Fallback de desenvolvimento: mantém o teste fluindo quando o GPS do navegador não bate com o ponto de origem.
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

-- Pausa temporária da oferta quando o motorista não aceitou em 15 segundos.
create or replace function public.snooze_driver_offer_rpc(p_ride_offer_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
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
    raise exception 'Cadastro de motorista não encontrado.';
  end if;

  update public.ride_offers ro
     set snoozed_until = now() + interval '15 seconds',
         offer_attempts = coalesce(ro.offer_attempts, 0) + 1,
         responded_at = now(),
         priority_score = greatest(0, coalesce(ro.priority_score, 0) - 25)
   where ro.id = p_ride_offer_id
     and ro.driver_id = v_driver.id
     and ro.status = 'pending'
   returning * into v_offer;

  if not found then
    return jsonb_build_object('offer', null, 'message', 'Oferta não encontrada ou já indisponível.');
  end if;

  return jsonb_build_object(
    'offer', to_jsonb(v_offer),
    'message', 'Oferta pausada por 15 segundos.'
  );
end;
$$;

-- Motorista puxa chamadas ativamente e recebe a fila ordenada.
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
  v_message text := 'Procurando chamadas próximas.';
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
    order by rr.created_at asc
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
      order by rr.created_at asc
      limit 1
    loop
      v_created := public.upsert_driver_offer_for_request(v_driver.id, v_req.id);
      v_total_created := v_total_created + coalesce(v_created, 0);
      v_test_fallback_used := true;
    end loop;
  end if;

  select coalesce(jsonb_agg(x.offer_json order by x.queue_order), '[]'::jsonb)
  into v_offers
  from (
    select
      row_number() over (
        order by
          coalesce(ro.offer_attempts, 0) asc,
          coalesce(ro.priority_score, 0) desc,
          coalesce(ro.distance_to_pickup_km, 9999) asc,
          rr.created_at asc
      ) as queue_order,
      to_jsonb(ro) || jsonb_build_object(
        'ride_requests', to_jsonb(rr),
        'search_meta', public.ride_search_meta_json(rr.search_started_at, rr.search_expires_at),
        'queue_position', row_number() over (
          order by
            coalesce(ro.offer_attempts, 0) asc,
            coalesce(ro.priority_score, 0) desc,
            coalesce(ro.distance_to_pickup_km, 9999) asc,
            rr.created_at asc
        ),
        'visible_seconds', 15
      ) as offer_json
    from public.ride_offers ro
    join public.ride_requests rr on rr.id = ro.ride_request_id
    where ro.driver_id = v_driver.id
      and ro.status = 'pending'
      and rr.status = 'searching'
      and coalesce(ro.snoozed_until, '-infinity'::timestamptz) <= now()
      and coalesce(rr.search_expires_at, coalesce(rr.search_started_at, rr.created_at) + interval '5 minutes') > now()
    order by
      coalesce(ro.offer_attempts, 0) asc,
      coalesce(ro.priority_score, 0) desc,
      coalesce(ro.distance_to_pickup_km, 9999) asc,
      rr.created_at asc
    limit 8
  ) x;

  if jsonb_array_length(coalesce(v_offers, '[]'::jsonb)) > 0 then
    v_message := 'Chamada encontrada. A primeira fica disponível por 15 segundos.';
  elsif v_test_fallback_used then
    v_message := 'Modo teste ativo. Aguardando a janela da próxima chamada.';
  elsif v_spatial_matches = 0 then
    v_message := 'Nenhuma chamada dentro do raio atual. Continuamos procurando.';
  else
    v_message := 'Existem chamadas próximas, mas estão em pausa temporária ou já foram respondidas.';
  end if;

  return jsonb_build_object(
    'offers', coalesce(v_offers, '[]'::jsonb),
    'created_offers_count', coalesce(v_total_created, 0),
    'pending_offers_count', jsonb_array_length(coalesce(v_offers, '[]'::jsonb)),
    'spatial_matches_count', coalesce(v_spatial_matches, 0),
    'dev_fallback_used', v_test_fallback_used,
    'offer_visible_seconds', 15,
    'message', v_message,
    'driver', to_jsonb(v_driver)
  );
end;
$$;

grant execute on function public.snooze_driver_offer_rpc(uuid) to authenticated;
grant execute on function public.upsert_driver_offer_for_request(uuid, uuid) to authenticated;
grant execute on function public.create_nearby_driver_offers(uuid, integer) to authenticated;
grant execute on function public.refresh_driver_available_offers_rpc() to authenticated;

notify pgrst, 'reload schema';
