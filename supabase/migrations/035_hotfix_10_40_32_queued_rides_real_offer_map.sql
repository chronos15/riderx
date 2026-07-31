-- RiderX Hotfix 10.40.32
-- 1) Aceite por notificacao atomico, sem depender da tela de apresentacao.
-- 2) Um motorista pode manter uma corrida ativa e reservar exatamente uma proxima.
-- 3) O cliente da corrida reservada acompanha o trecho atual do motorista e o
--    deslocamento futuro ate o seu embarque.

create extension if not exists postgis;
create extension if not exists pgcrypto;

alter table public.ride_requests
  add column if not exists queued_behind_ride_id uuid references public.rides(id) on delete set null,
  add column if not exists queued_at timestamptz,
  add column if not exists activated_at timestamptz;

alter table public.rides
  add column if not exists queued_behind_ride_id uuid references public.rides(id) on delete set null,
  add column if not exists queued_at timestamptz,
  add column if not exists activated_at timestamptz;

alter table public.ride_requests drop constraint if exists ride_requests_status_check;
alter table public.ride_requests
  add constraint ride_requests_status_check
  check (status in (
    'awaiting_payment', 'searching', 'queued', 'accepted', 'driver_arriving',
    'driver_arrived', 'in_progress', 'completed', 'cancelled', 'expired'
  ));

alter table public.rides drop constraint if exists rides_status_check;
alter table public.rides
  add constraint rides_status_check
  check (status in (
    'queued', 'accepted', 'driver_arriving', 'driver_arrived',
    'in_progress', 'completed', 'cancelled'
  ));

drop index if exists public.uq_active_ride_request_per_client;
create unique index uq_active_ride_request_per_client
  on public.ride_requests(client_id)
  where status in (
    'awaiting_payment', 'searching', 'queued', 'accepted', 'driver_arriving',
    'driver_arrived', 'in_progress'
  );

-- Mantem a regra antiga para a corrida em execucao e cria uma segunda trava
-- separada para a unica corrida reservada.
drop index if exists public.uq_active_ride_per_driver;
create unique index uq_active_ride_per_driver
  on public.rides(driver_id)
  where status in ('accepted','driver_arriving','driver_arrived','in_progress');

create unique index if not exists uq_queued_ride_per_driver
  on public.rides(driver_id)
  where status = 'queued';

-- Uma corrida reservada ainda pode ser cancelada normalmente por cliente ou
-- motorista, sempre sem taxa antes de ser promovida para driver_arriving.
update public.ride_cancellation_reasons
set allowed_statuses = array_append(allowed_statuses, 'queued')
where active
  and allowed_statuses && array[
    'awaiting_payment', 'searching', 'accepted', 'driver_arriving'
  ]::text[]
  and not ('queued' = any(allowed_statuses));

create index if not exists idx_rides_queue_promotion
  on public.rides(driver_id, queued_at, created_at)
  where status = 'queued';

create index if not exists idx_ride_requests_queue_parent
  on public.ride_requests(queued_behind_ride_id)
  where status = 'queued';

-- O ponto de despacho de uma proxima corrida e o destino da corrida atual.
-- Para um motorista livre continua sendo a posicao GPS atual.
create or replace function public.driver_dispatch_anchor(p_driver_id uuid)
returns geography(Point, 4326)
language sql
stable
security definer
set search_path = public, extensions
as $$
  select coalesce(
    (
      select st_setsrid(st_makepoint(r.destination_lng, r.destination_lat), 4326)::geography
      from public.rides r
      where r.driver_id = p_driver_id
        and (
          r.status in ('accepted','driver_arriving','driver_arrived','in_progress')
          or (
            r.status = 'completed'
            and r.payment_channel = 'physical'
            and coalesce(r.payment_status, 'pending') <> 'paid'
          )
        )
        and r.destination_lat is not null
        and r.destination_lng is not null
      order by case when r.status = 'completed' then 1 else 0 end, r.created_at desc
      limit 1
    ),
    d.current_location,
    case
      when d.current_lat is not null and d.current_lng is not null
      then st_setsrid(st_makepoint(d.current_lng, d.current_lat), 4326)::geography
      else null
    end
  )
  from public.drivers d
  where d.id = p_driver_id;
$$;

create or replace function public.driver_has_queue_capacity(p_driver_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select not exists (
    select 1
    from public.rides r
    where r.driver_id = p_driver_id
      and (
        r.status = 'queued'
        or (
          r.status = 'completed'
          and r.payment_channel = 'physical'
          and coalesce(r.payment_status, 'pending') <> 'paid'
        )
      )
  );
$$;

-- Recalcula a distancia da oferta a partir do destino da corrida atual quando
-- o motorista estiver ocupado. Isso evita oferecer B como se ele pudesse
-- abandonar A no meio do percurso.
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
  v_dispatch_location geography(Point, 4326);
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
  if not found or not public.driver_has_queue_capacity(v_driver.id) then
    return 0;
  end if;

  select * into v_request
  from public.ride_requests
  where id = p_ride_request_id
    and status = 'searching'
    and coalesce(
      search_expires_at,
      coalesce(search_started_at, created_at) + interval '5 minutes'
    ) > clock_timestamp()
  limit 1;
  if not found then return 0; end if;

  if not public.driver_accepts_payment_option(
    v_driver.id,
    v_request.payment_method,
    v_request.payment_timing,
    v_request.payment_channel
  ) then
    return 0;
  end if;

  v_dispatch_location := public.driver_dispatch_anchor(v_driver.id);
  v_pickup := coalesce(
    v_request.pickup_location,
    case when v_request.pickup_lat is not null and v_request.pickup_lng is not null
      then st_setsrid(st_makepoint(v_request.pickup_lng, v_request.pickup_lat), 4326)::geography
      else null
    end
  );
  v_distance := case
    when v_dispatch_location is not null and v_pickup is not null
      then round((st_distance(v_dispatch_location, v_pickup) / 1000)::numeric, 2)
    else null
  end;

  select coalesce(offer_attempts, 0) into v_existing_attempts
  from public.ride_offers
  where ride_request_id = p_ride_request_id
    and driver_id = p_driver_id
  limit 1;

  v_priority :=
    greatest(0, 200 - coalesce(v_distance, 80) * 4)
    + least(
      60,
      greatest(
        0,
        extract(epoch from (
          clock_timestamp() - coalesce(v_request.search_started_at, v_request.created_at, clock_timestamp())
        )) / 5
      )
    )
    + coalesce(v_driver.rating, 0) * 2
    - coalesce(v_existing_attempts, 0) * 18;

  insert into public.ride_offers(
    ride_request_id, driver_id, status, distance_to_pickup_km,
    sent_at, responded_at, snoozed_until, offer_attempts,
    priority_score, visible_duration_seconds
  ) values (
    p_ride_request_id, p_driver_id, 'pending', v_distance,
    clock_timestamp(), null, null, 0, v_priority, 15
  )
  on conflict (ride_request_id, driver_id) do update
    set status = case
          when public.ride_offers.status in ('accepted', 'rejected')
            then public.ride_offers.status
          else 'pending'
        end,
        distance_to_pickup_km = excluded.distance_to_pickup_km,
        priority_score = excluded.priority_score,
        visible_duration_seconds = excluded.visible_duration_seconds,
        sent_at = case
          when public.ride_offers.status in ('expired', 'cancelled')
            then clock_timestamp()
          else public.ride_offers.sent_at
        end,
        responded_at = case
          when public.ride_offers.status in ('expired', 'cancelled') then null
          else public.ride_offers.responded_at
        end,
        presented_at = case
          when public.ride_offers.status in ('expired', 'cancelled') then null
          else public.ride_offers.presented_at
        end,
        visible_until = case
          when public.ride_offers.status in ('expired', 'cancelled') then null
          else public.ride_offers.visible_until
        end
    where public.ride_offers.status <> 'accepted';

  get diagnostics v_row_count = row_count;
  return coalesce(v_row_count, 0);
end;
$$;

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
  v_started timestamptz;
  v_expires timestamptz;
begin
  select * into v_request
  from public.ride_requests rr
  where rr.id = p_ride_request_id
    and rr.status = 'searching'
  for update;
  if not found then return 0; end if;

  v_started := coalesce(v_request.search_started_at, v_request.created_at, clock_timestamp());
  v_expires := coalesce(v_request.search_expires_at, v_started + interval '5 minutes');
  if clock_timestamp() >= v_expires then
    update public.ride_requests
       set status = 'expired', updated_at = clock_timestamp()
     where id = v_request.id and status = 'searching';
    update public.ride_offers
       set status = 'expired', responded_at = clock_timestamp()
     where ride_request_id = v_request.id and status = 'pending';
    return 0;
  end if;

  v_pickup := coalesce(
    v_request.pickup_location,
    case when v_request.pickup_lat is not null and v_request.pickup_lng is not null
      then st_setsrid(st_makepoint(v_request.pickup_lng, v_request.pickup_lat), 4326)::geography
      else null
    end
  );
  if v_pickup is null then return 0; end if;

  v_radius_km := public.ride_search_radius_km(v_started);
  update public.ride_requests
     set search_started_at = v_started,
         search_expires_at = v_expires,
         search_radius_km = v_radius_km,
         updated_at = clock_timestamp()
   where id = v_request.id;

  for v_driver in
    select d.id, public.driver_dispatch_anchor(d.id) as dispatch_location
    from public.drivers d
    where d.approval_status = 'approved'
      and d.is_online = true
      and coalesce(d.last_location_at, clock_timestamp()) > clock_timestamp() - interval '24 hours'
      and public.driver_has_queue_capacity(d.id)
    order by
      case
        when public.driver_dispatch_anchor(d.id) is null then 1
        else 0
      end,
      case
        when public.driver_dispatch_anchor(d.id) is null then null
        else st_distance(public.driver_dispatch_anchor(d.id), v_pickup)
      end
    limit greatest(1, coalesce(p_limit, 12))
  loop
    if v_driver.dispatch_location is not null
       and st_dwithin(v_driver.dispatch_location, v_pickup, v_radius_km * 1000) then
      v_count := v_count + public.upsert_driver_offer_for_request(v_driver.id, v_request.id);
    end if;
  end loop;

  return v_count;
end;
$$;

-- O polling do motorista continua ativo durante A, mas para assim que B estiver
-- reservada. A busca usa o destino de A como ancora espacial.
create or replace function public.refresh_driver_available_offers_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_driver public.drivers;
  v_dispatch_location geography(Point, 4326);
  v_req record;
  v_created integer := 0;
  v_total_created integer := 0;
  v_offers jsonb := '[]'::jsonb;
  v_message text := 'Procurando chamadas proximas.';
begin
  if auth.uid() is null then raise exception 'Usuario nao autenticado.'; end if;

  select * into v_driver
  from public.drivers d
  where d.user_id = auth.uid()
  limit 1;
  if not found then raise exception 'Cadastro de motorista nao encontrado.'; end if;
  if v_driver.approval_status <> 'approved' then raise exception 'Motorista nao aprovado.'; end if;
  if v_driver.is_online is not true then
    return jsonb_build_object(
      'offers', '[]'::jsonb,
      'created_offers_count', 0,
      'pending_offers_count', 0,
      'message', 'Motorista offline.',
      'driver', to_jsonb(v_driver)
    );
  end if;

  if not public.driver_has_queue_capacity(v_driver.id) then
    update public.ride_offers
       set status = 'expired', responded_at = coalesce(responded_at, clock_timestamp())
     where driver_id = v_driver.id and status = 'pending';
    return jsonb_build_object(
      'offers', '[]'::jsonb,
      'created_offers_count', 0,
      'pending_offers_count', 0,
      'message', 'Proxima corrida ja reservada.',
      'driver', to_jsonb(v_driver)
    );
  end if;

  v_dispatch_location := public.driver_dispatch_anchor(v_driver.id);
  if v_dispatch_location is null then
    return jsonb_build_object(
      'offers', '[]'::jsonb,
      'created_offers_count', 0,
      'pending_offers_count', 0,
      'message', 'Localizacao do motorista indisponivel.',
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
      and rr.created_at > clock_timestamp() - interval '2 hours'
      and coalesce(
        rr.search_expires_at,
        coalesce(rr.search_started_at, rr.created_at) + interval '5 minutes'
      ) > clock_timestamp()
    order by rr.created_at asc
    limit 50
  loop
    if v_req.pickup_location is not null
       and st_dwithin(
         v_req.pickup_location,
         v_dispatch_location,
         coalesce(v_req.radius_km, 5) * 1000
       ) then
      v_created := public.upsert_driver_offer_for_request(v_driver.id, v_req.id);
      v_total_created := v_total_created + coalesce(v_created, 0);
    end if;
  end loop;

  select coalesce(jsonb_agg(x.offer_json order by x.queue_order), '[]'::jsonb)
  into v_offers
  from (
    select
      row_number() over (
        order by
          coalesce(ro.offer_attempts, 0),
          coalesce(ro.priority_score, 0) desc,
          coalesce(ro.distance_to_pickup_km, 9999),
          rr.created_at
      ) as queue_order,
      to_jsonb(ro) || jsonb_build_object(
        'ride_requests', to_jsonb(rr),
        'queue_position', row_number() over (
          order by
            coalesce(ro.offer_attempts, 0),
            coalesce(ro.priority_score, 0) desc,
            coalesce(ro.distance_to_pickup_km, 9999),
            rr.created_at
        ),
        'visible_seconds', coalesce(ro.visible_duration_seconds, 15)
      ) as offer_json
    from public.ride_offers ro
    join public.ride_requests rr on rr.id = ro.ride_request_id
    where ro.driver_id = v_driver.id
      and ro.status = 'pending'
      and rr.status = 'searching'
      and coalesce(ro.snoozed_until, '-infinity'::timestamptz) <= clock_timestamp()
      and coalesce(
        rr.search_expires_at,
        coalesce(rr.search_started_at, rr.created_at) + interval '5 minutes'
      ) > clock_timestamp()
    order by
      coalesce(ro.offer_attempts, 0),
      coalesce(ro.priority_score, 0) desc,
      coalesce(ro.distance_to_pickup_km, 9999),
      rr.created_at
    limit 8
  ) x;

  if jsonb_array_length(v_offers) > 0 then
    v_message := 'Chamada encontrada para agora ou para depois da corrida atual.';
  end if;

  return jsonb_build_object(
    'offers', v_offers,
    'created_offers_count', v_total_created,
    'pending_offers_count', jsonb_array_length(v_offers),
    'message', v_message,
    'driver', to_jsonb(v_driver),
    'dispatch_anchor', st_asgeojson(v_dispatch_location::geometry)::jsonb
  );
end;
$$;


-- RPC efetivamente consumida pelo app. Mantem a apresentacao por janela do
-- Hotfix 10.35, mas usa a ancora futura e a capacidade de fila desta versao.
create or replace function public.refresh_driver_dynamic_offers_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_legacy jsonb;
  v_driver public.drivers;
  v_offers jsonb := '[]'::jsonb;
  v_config jsonb;
  v_count integer := 0;
begin
  v_legacy := public.refresh_driver_available_offers_rpc();

  select * into v_driver
  from public.drivers
  where user_id = auth.uid()
  limit 1;
  if v_driver.id is null then
    raise exception 'Cadastro de motorista nao encontrado.';
  end if;
  if v_driver.approval_status <> 'approved' then
    raise exception 'Motorista nao aprovado.';
  end if;

  v_config := public.operation_config_for_region((
    select sr.id
    from public.service_regions sr
    where sr.active
      and sr.area is not null
      and v_driver.current_lat is not null
      and v_driver.current_lng is not null
      and st_covers(
        sr.area::geometry,
        st_setsrid(st_makepoint(v_driver.current_lng, v_driver.current_lat), 4326)
      )
    order by sr.updated_at desc
    limit 1
  ));

  if v_driver.is_online is not true then
    return jsonb_build_object(
      'offers', '[]'::jsonb,
      'pending_offers_count', 0,
      'created_offers_count', 0,
      'operation_config', v_config,
      'offer_visible_seconds', (v_config ->> 'offer_timeout_seconds')::integer,
      'message', 'Motorista offline.',
      'driver', to_jsonb(v_driver)
    );
  end if;

  if not public.driver_has_queue_capacity(v_driver.id) then
    return jsonb_build_object(
      'offers', '[]'::jsonb,
      'pending_offers_count', 0,
      'created_offers_count', 0,
      'operation_config', v_config,
      'offer_visible_seconds', (v_config ->> 'offer_timeout_seconds')::integer,
      'message', 'Proxima corrida ja reservada.',
      'driver', to_jsonb(v_driver)
    );
  end if;

  -- Somente apresentacoes realmente vencidas entram em pausa. Ofertas ainda
  -- nao renderizadas continuam com presented_at/visible_until nulos.
  update public.ride_offers ro
     set snoozed_until = clock_timestamp() + make_interval(
           secs => greatest(5, coalesce(ro.visible_duration_seconds, 15))
         ),
         presented_at = null,
         visible_until = null,
         offer_attempts = coalesce(ro.offer_attempts, 0) + 1,
         responded_at = clock_timestamp(),
         priority_score = greatest(0, coalesce(ro.priority_score, 0) - 25)
   where ro.driver_id = v_driver.id
     and ro.status = 'pending'
     and ro.presented_at is not null
     and coalesce(ro.visible_until, ro.presented_at) <= clock_timestamp();

  select coalesce(jsonb_agg(item order by queue_position), '[]'::jsonb),
         count(*)::integer
    into v_offers, v_count
  from (
    select
      row_number() over (
        order by
          coalesce(ro.offer_attempts, 0),
          coalesce(ro.priority_score, 0) desc,
          coalesce(ro.distance_to_pickup_km, 9999),
          rr.created_at
      ) as queue_position,
      to_jsonb(ro) || jsonb_build_object(
        'ride_requests', to_jsonb(rr),
        'search_meta', public.dynamic_ride_search_meta(rr.id),
        'queue_position', row_number() over (
          order by
            coalesce(ro.offer_attempts, 0),
            coalesce(ro.priority_score, 0) desc,
            coalesce(ro.distance_to_pickup_km, 9999),
            rr.created_at
        ),
        'visible_seconds', ro.visible_duration_seconds,
        'client', jsonb_build_object(
          'name', split_part(coalesce(cp.name, 'Cliente'), ' ', 1),
          'rating', coalesce(cr.average_rating, 0),
          'ratings_count', coalesce(cr.ratings_count, 0)
        )
      ) as item
    from public.ride_offers ro
    join public.ride_requests rr on rr.id = ro.ride_request_id
    left join public.profiles cp on cp.id = rr.client_id
    left join lateral (
      select
        round(avg(r.rating)::numeric, 2) as average_rating,
        count(*)::integer as ratings_count
      from public.ratings r
      where r.to_user_id = rr.client_id
    ) cr on true
    where ro.driver_id = v_driver.id
      and ro.status = 'pending'
      and rr.status = 'searching'
      and coalesce(ro.snoozed_until, '-infinity'::timestamptz) <= clock_timestamp()
      and (
        ro.presented_at is null
        or coalesce(ro.visible_until, ro.presented_at) > clock_timestamp()
      )
      and coalesce(
        rr.search_expires_at,
        rr.created_at + interval '5 minutes'
      ) > clock_timestamp()
      and coalesce(ro.distance_to_pickup_km, 0) <=
          public.ride_search_radius_for_request(rr.id)
    order by
      coalesce(ro.offer_attempts, 0),
      coalesce(ro.priority_score, 0) desc,
      coalesce(ro.distance_to_pickup_km, 9999),
      rr.created_at
    limit 8
  ) q;

  return jsonb_build_object(
    'offers', v_offers,
    'pending_offers_count', v_count,
    'created_offers_count', coalesce(
      (v_legacy ->> 'created_offers_count')::integer,
      0
    ),
    'operation_config', v_config,
    'offer_visible_seconds', (v_config ->> 'offer_timeout_seconds')::integer,
    'message', case
      when v_count > 0 then 'Chamada pronta para ser apresentada ao motorista.'
      else 'Procurando chamadas dentro das regioes atendidas.'
    end,
    'driver', to_jsonb(v_driver),
    'dispatch_anchor', v_legacy -> 'dispatch_anchor'
  );
end;
$$;

-- Aceite por ID da oferta. O primeiro update abre a janela caso a acao tenha
-- vindo diretamente da notificacao; o segundo update e validado pelos triggers
-- de janela e compatibilidade ja existentes.
create or replace function public.accept_driver_offer_rpc(p_ride_offer_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_vehicle public.vehicles;
  v_offer public.ride_offers;
  v_request public.ride_requests;
  v_active_ride public.rides;
  v_queued_ride public.rides;
  v_ride public.rides;
  v_status text;
  v_boarding_code text;
  v_seconds integer;
  v_now timestamptz := clock_timestamp();
begin
  if v_user_id is null then raise exception 'Usuario nao autenticado.'; end if;

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  for update;
  if not found then raise exception 'Cadastro de motorista nao encontrado.'; end if;
  if v_driver.approval_status <> 'approved' or v_driver.is_online is not true then
    raise exception 'Motorista precisa estar aprovado e online.';
  end if;

  select * into v_offer
  from public.ride_offers ro
  where ro.id = p_ride_offer_id
    and ro.driver_id = v_driver.id
  for update;
  if not found then
    raise exception 'Oferta indisponivel para este motorista.';
  end if;

  -- Idempotencia real para toque duplo ou retorno HTTP perdido. Uma oferta ja
  -- aceita pelo mesmo motorista devolve exatamente a corrida gravada.
  if v_offer.status = 'accepted' then
    select * into v_ride
    from public.rides r
    where r.ride_request_id = v_offer.ride_request_id
      and r.driver_id = v_driver.id
    order by r.created_at desc
    limit 1;
    if v_ride.id is null then
      raise exception 'Oferta aceita sem corrida associada. Sincronize novamente.';
    end if;
    select * into v_request
    from public.ride_requests rr
    where rr.id = v_offer.ride_request_id;
    select * into v_vehicle
    from public.vehicles ve
    where ve.id = v_ride.vehicle_id;
    return jsonb_build_object(
      'ride_request', to_jsonb(v_request),
      'ride', to_jsonb(v_ride) - 'boarding_code',
      'driver', to_jsonb(v_driver),
      'vehicle', case when v_vehicle.id is null then null else to_jsonb(v_vehicle) end,
      'queued', v_ride.status = 'queued',
      'idempotent', true
    );
  end if;

  if v_offer.status <> 'pending' then
    raise exception 'Oferta indisponivel para este motorista.';
  end if;

  select * into v_request
  from public.ride_requests rr
  where rr.id = v_offer.ride_request_id
  for update;
  if not found or v_request.status <> 'searching' then
    raise exception 'Corrida nao esta mais disponivel.';
  end if;
  if coalesce(v_request.search_expires_at, v_request.created_at + interval '5 minutes') <= v_now then
    raise exception 'A busca desta corrida foi encerrada.';
  end if;
  if coalesce(v_offer.snoozed_until, '-infinity'::timestamptz) > v_now then
    raise exception 'Esta chamada esta temporariamente pausada.';
  end if;

  select * into v_active_ride
  from public.rides r
  where r.driver_id = v_driver.id
    and (
      r.status in ('accepted','driver_arriving','driver_arrived','in_progress')
      or (
        r.status = 'completed'
        and r.payment_channel = 'physical'
        and coalesce(r.payment_status, 'pending') <> 'paid'
      )
    )
  order by case when r.status = 'completed' then 1 else 0 end, r.created_at desc
  limit 1
  for update;

  select * into v_queued_ride
  from public.rides r
  where r.driver_id = v_driver.id
    and r.status = 'queued'
  order by r.queued_at asc nulls last, r.created_at asc
  limit 1
  for update;

  if v_active_ride.id is not null and v_queued_ride.id is not null then
    raise exception 'Voce ja reservou a proxima corrida.';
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
    raise exception 'Cadastre e aprove um veiculo antes de aceitar corridas.';
  end if;

  v_seconds := greatest(5, coalesce(v_offer.visible_duration_seconds, 15));
  if v_offer.presented_at is null or v_offer.visible_until is null then
    update public.ride_offers
       set presented_at = v_now,
           visible_until = v_now + make_interval(secs => v_seconds)
     where id = v_offer.id
     returning * into v_offer;
  elsif v_offer.visible_until <= v_now then
    raise exception 'O tempo desta chamada expirou.';
  end if;

  v_status := case when v_active_ride.id is null then 'driver_arriving' else 'queued' end;
  v_boarding_code := lpad((floor(random() * 10000))::integer::text, 4, '0');

  update public.ride_requests
     set status = v_status,
         selected_driver_id = v_driver.id,
         accepted_at = coalesce(accepted_at, v_now),
         queued_behind_ride_id = case when v_status = 'queued' then v_active_ride.id else null end,
         queued_at = case when v_status = 'queued' then v_now else null end,
         activated_at = case when v_status = 'queued' then null else v_now end,
         state_version = coalesce(state_version, 0) + 1,
         updated_at = v_now
   where id = v_request.id
   returning * into v_request;

  update public.ride_offers
     set status = case when id = v_offer.id then 'accepted' else 'expired' end,
         responded_at = v_now
   where ride_request_id = v_request.id
     and status = 'pending';

  -- Ao ocupar a unica vaga futura, limpa chamadas concorrentes desse motorista.
  if v_status = 'queued' then
    update public.ride_offers
       set status = 'expired', responded_at = coalesce(responded_at, v_now)
     where driver_id = v_driver.id
       and id <> v_offer.id
       and status = 'pending';
  end if;

  insert into public.rides (
    ride_request_id, client_id, driver_id, vehicle_id,
    pickup_address, pickup_lat, pickup_lng,
    destination_address, destination_lat, destination_lng,
    distance_km, duration_min, final_price,
    payment_method, payment_status, vehicle_category,
    boarding_code, status, last_status_at,
    queued_behind_ride_id, queued_at, activated_at
  ) values (
    v_request.id, v_request.client_id, v_driver.id, v_vehicle.id,
    v_request.pickup_address, v_request.pickup_lat, v_request.pickup_lng,
    v_request.destination_address, v_request.destination_lat, v_request.destination_lng,
    v_request.estimated_distance_km, v_request.estimated_duration_min, v_request.estimated_price,
    v_request.payment_method, 'pending', v_request.vehicle_category,
    v_boarding_code, v_status, v_now,
    case when v_status = 'queued' then v_active_ride.id else null end,
    case when v_status = 'queued' then v_now else null end,
    case when v_status = 'queued' then null else v_now end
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
    'vehicle', to_jsonb(v_vehicle),
    'queued', v_status = 'queued',
    'active_ride', case
      when v_active_ride.id is null then null
      else jsonb_build_object(
        'id', v_active_ride.id,
        'status', v_active_ride.status,
        'destination_lat', v_active_ride.destination_lat,
        'destination_lng', v_active_ride.destination_lng
      )
    end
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
  v_driver_id uuid;
  v_offer_id uuid;
begin
  select id into v_driver_id
  from public.drivers
  where user_id = auth.uid()
  limit 1;
  if v_driver_id is null then raise exception 'Cadastro de motorista nao encontrado.'; end if;

  select ro.id into v_offer_id
  from public.ride_offers ro
  where ro.ride_request_id = p_ride_request_id
    and ro.driver_id = v_driver_id
    and ro.status = 'pending'
  order by ro.sent_at desc
  limit 1;
  if v_offer_id is null then raise exception 'Oferta indisponivel para este motorista.'; end if;
  return public.accept_driver_offer_rpc(v_offer_id);
end;
$$;

-- Promove B automaticamente quando A termina ou e cancelada. O update em
-- rides/ride_requests e recebido por Realtime nos dois aplicativos.
create or replace function public.promote_next_queued_ride()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_next public.rides;
  v_now timestamptz := clock_timestamp();
begin
  if new.status not in ('completed','cancelled') then
    return new;
  end if;

  -- Cancelar somente B não pode derrubar o motorista enquanto A continua.
  if old.status = 'queued' and new.status = 'cancelled' then
    if exists (
      select 1 from public.rides active
      where active.driver_id = new.driver_id
        and active.id <> new.id
        and active.status in ('accepted','driver_arriving','driver_arrived','in_progress')
    ) then
      update public.drivers
         set is_online = true, updated_at = v_now
       where id = new.driver_id and approval_status = 'approved';
    end if;
    return new;
  end if;

  -- Uma corrida física concluída ainda pertence ao fluxo ativo até o motorista
  -- confirmar o recebimento. B só é promovida após esse fechamento financeiro.
  if new.status = 'completed'
     and new.payment_channel = 'physical'
     and coalesce(new.payment_status, 'pending') <> 'paid' then
    return new;
  end if;

  if old.status not in ('accepted','driver_arriving','driver_arrived','in_progress')
     and not (
       old.status = 'completed'
       and coalesce(old.payment_status, 'pending') <> 'paid'
       and new.payment_status = 'paid'
     ) then
    return new;
  end if;

  select * into v_next
  from public.rides r
  where r.driver_id = new.driver_id
    and r.status = 'queued'
  order by r.queued_at asc nulls last, r.created_at asc
  limit 1
  for update skip locked;

  if v_next.id is null then return new; end if;

  update public.rides
     set status = 'driver_arriving',
         queued_behind_ride_id = null,
         activated_at = v_now,
         last_status_at = v_now,
         state_version = coalesce(state_version, 0) + 1,
         updated_at = v_now
   where id = v_next.id;

  update public.ride_requests
     set status = 'driver_arriving',
         queued_behind_ride_id = null,
         activated_at = v_now,
         state_version = coalesce(state_version, 0) + 1,
         updated_at = v_now
   where id = v_next.ride_request_id;

  -- O cancelamento seguro antigo coloca o motorista offline ao cancelar A.
  -- Como B já estava contratada, a promoção restaura o estado operacional.
  update public.drivers
     set is_online = true, updated_at = v_now
   where id = new.driver_id and approval_status = 'approved';

  return new;
end;
$$;

drop trigger if exists trg_promote_next_queued_ride on public.rides;
create trigger trg_promote_next_queued_ride
after update of status, payment_status on public.rides
for each row execute function public.promote_next_queued_ride();

-- Estado do motorista: preserva A em ride e entrega B separadamente.
create or replace function public.get_driver_active_ride_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_driver public.drivers;
  v_ride public.rides;
  v_client public.profiles;
  v_vehicle public.vehicles;
  v_offer public.ride_offers;
  v_queued public.rides;
  v_queued_client public.profiles;
  v_queued_vehicle public.vehicles;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  select * into v_driver from public.drivers where user_id = v_user limit 1;
  if not found then
    return jsonb_build_object(
      'driver', null, 'ride', null, 'client', null, 'vehicle', null,
      'offer', null, 'queued_ride', null, 'queued_client', null,
      'queued_vehicle', null
    );
  end if;

  select * into v_ride
  from public.rides
  where driver_id = v_driver.id
    and (
      status in ('accepted','driver_arriving','driver_arrived','in_progress')
      or (
        status = 'completed'
        and payment_channel = 'physical'
        and coalesce(payment_status, 'pending') <> 'paid'
      )
    )
  order by case when status = 'completed' then 1 else 0 end, created_at desc
  limit 1;

  if v_ride.client_id is not null then
    select * into v_client from public.profiles where id = v_ride.client_id;
  end if;
  if v_ride.vehicle_id is not null then
    select * into v_vehicle from public.vehicles where id = v_ride.vehicle_id;
  end if;

  select * into v_queued
  from public.rides
  where driver_id = v_driver.id and status = 'queued'
  order by queued_at asc nulls last, created_at asc
  limit 1;
  if v_queued.client_id is not null then
    select * into v_queued_client from public.profiles where id = v_queued.client_id;
  end if;
  if v_queued.vehicle_id is not null then
    select * into v_queued_vehicle from public.vehicles where id = v_queued.vehicle_id;
  end if;

  select * into v_offer
  from public.ride_offers
  where driver_id = v_driver.id and status = 'pending'
  order by sent_at desc
  limit 1;

  return jsonb_build_object(
    'driver', to_jsonb(v_driver),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) - 'boarding_code' end,
    'client', case when v_client.id is null then null else to_jsonb(v_client) end,
    'vehicle', case when v_vehicle.id is null then null else to_jsonb(v_vehicle) end,
    'offer', case when v_offer.id is null then null else to_jsonb(v_offer) end,
    'queued_ride', case when v_queued.id is null then null else to_jsonb(v_queued) - 'boarding_code' end,
    'queued_client', case when v_queued_client.id is null then null else to_jsonb(v_queued_client) end,
    'queued_vehicle', case when v_queued_vehicle.id is null then null else to_jsonb(v_queued_vehicle) end,
    'queue_capacity', v_queued.id is null
  );
end;
$$;

-- Estado do cliente B: nunca expoe dados pessoais de A; entrega somente o
-- ponto final da corrida atual necessario para desenhar o quadrado intermediario.
create or replace function public.get_my_active_ride_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_request public.ride_requests;
  v_ride public.rides;
  v_driver public.drivers;
  v_driver_profile public.profiles;
  v_vehicle public.vehicles;
  v_driver_current public.rides;
  v_driver_current_navigation public.ride_navigation_routes;
  v_offers integer := 0;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;

  select * into v_request
  from public.ride_requests
  where client_id = v_user
    and status in (
      'awaiting_payment','searching','queued','accepted','driver_arriving',
      'driver_arrived','in_progress'
    )
  order by created_at desc
  limit 1;

  if not found then
    select * into v_ride
    from public.rides
    where client_id = v_user
      and status = 'completed'
      and client_payment_dismissed_at is null
      and coalesce(payment_status, 'pending') not in (
        'paid','refunded','partially_refunded','charged_back'
      )
    order by finished_at desc nulls last, created_at desc
    limit 1;
    if found then
      select * into v_request from public.ride_requests where id = v_ride.ride_request_id;
    else
      return jsonb_build_object(
        'ride_request', null, 'ride', null, 'driver', null,
        'driver_profile', null, 'vehicle', null, 'offers_count', 0,
        'driver_current_ride', null
      );
    end if;
  else
    select * into v_ride
    from public.rides
    where ride_request_id = v_request.id
    limit 1;
  end if;

  if v_ride.driver_id is not null then
    select * into v_driver from public.drivers where id = v_ride.driver_id;
    select * into v_driver_profile from public.profiles where id = v_driver.user_id;
  end if;
  if v_ride.vehicle_id is not null then
    select * into v_vehicle from public.vehicles where id = v_ride.vehicle_id;
  end if;

  if v_ride.status = 'queued' then
    select * into v_driver_current
    from public.rides r
    where r.driver_id = v_ride.driver_id
      and r.id <> v_ride.id
      and (
        r.status in ('accepted','driver_arriving','driver_arrived','in_progress')
        or (
          r.status = 'completed'
          and r.payment_channel = 'physical'
          and coalesce(r.payment_status, 'pending') <> 'paid'
        )
      )
    order by case when r.status = 'completed' then 1 else 0 end, r.created_at desc
    limit 1;

    if v_driver_current.id is not null then
      select * into v_driver_current_navigation
      from public.ride_navigation_routes nr
      where nr.ride_id = v_driver_current.id
      order by nr.updated_at desc
      limit 1;
    end if;
  end if;

  select count(*)::integer into v_offers
  from public.ride_offers
  where ride_request_id = v_request.id;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) end,
    'driver', case when v_driver.id is null then null else to_jsonb(v_driver) end,
    'driver_profile', case when v_driver_profile.id is null then null else to_jsonb(v_driver_profile) end,
    'vehicle', case when v_vehicle.id is null then null else to_jsonb(v_vehicle) end,
    'boarding_code', case when v_ride.id is null then null else v_ride.boarding_code end,
    'offers_count', coalesce(v_offers, 0),
    'payment_required', v_request.status = 'awaiting_payment',
    'driver_current_ride', case
      when v_driver_current.id is null then null
      else jsonb_build_object(
        'id', v_driver_current.id,
        'status', v_driver_current.status,
        'pickup_lat', v_driver_current.pickup_lat,
        'pickup_lng', v_driver_current.pickup_lng,
        'destination_lat', v_driver_current.destination_lat,
        'destination_lng', v_driver_current.destination_lng
      )
    end,
    'driver_current_navigation_route', case
      when v_driver_current_navigation.ride_id is null then null
      else jsonb_build_object(
        'ride_id', v_driver_current_navigation.ride_id,
        'driver_id', v_driver_current_navigation.driver_id,
        'route_id', v_driver_current_navigation.route_id,
        'encoded_polyline', v_driver_current_navigation.encoded_polyline,
        'geometry_format', v_driver_current_navigation.geometry_format,
        'distance_m', v_driver_current_navigation.distance_m,
        'duration_s', v_driver_current_navigation.duration_s,
        'heading_to_pickup', v_driver_current_navigation.heading_to_pickup,
        'updated_at', v_driver_current_navigation.updated_at
      )
    end
  ) || case
    when v_request.status = 'searching'
      then coalesce(public.dynamic_ride_search_meta(v_request.id), '{}'::jsonb)
    else '{}'::jsonb
  end;
end;
$$;

-- Fecha a execucao anonima das RPCs SECURITY DEFINER. As funcoes auxiliares
-- continuam disponiveis para as RPCs/Edge Functions pelo papel proprietario.
revoke all on function public.driver_dispatch_anchor(uuid) from public, anon;
revoke all on function public.driver_has_queue_capacity(uuid) from public, anon;
revoke all on function public.upsert_driver_offer_for_request(uuid, uuid) from public, anon;
revoke all on function public.create_nearby_driver_offers(uuid, integer) from public, anon;
revoke all on function public.refresh_driver_available_offers_rpc() from public, anon;
revoke all on function public.refresh_driver_dynamic_offers_rpc() from public, anon;
revoke all on function public.accept_driver_offer_rpc(uuid) from public, anon;
revoke all on function public.accept_ride_rpc(uuid) from public, anon;
revoke all on function public.promote_next_queued_ride() from public, anon;
revoke all on function public.get_driver_active_ride_rpc() from public, anon;
revoke all on function public.get_my_active_ride_rpc() from public, anon;

grant execute on function public.driver_dispatch_anchor(uuid) to authenticated, service_role;
grant execute on function public.driver_has_queue_capacity(uuid) to authenticated, service_role;
grant execute on function public.upsert_driver_offer_for_request(uuid, uuid) to authenticated, service_role;
grant execute on function public.create_nearby_driver_offers(uuid, integer) to authenticated, service_role;
grant execute on function public.refresh_driver_available_offers_rpc() to authenticated, service_role;
grant execute on function public.refresh_driver_dynamic_offers_rpc() to authenticated, service_role;
grant execute on function public.accept_driver_offer_rpc(uuid) to authenticated, service_role;
grant execute on function public.accept_ride_rpc(uuid) to authenticated, service_role;
grant execute on function public.get_driver_active_ride_rpc() to authenticated, service_role;
grant execute on function public.get_my_active_ride_rpc() to authenticated, service_role;

notify pgrst, 'reload schema';
