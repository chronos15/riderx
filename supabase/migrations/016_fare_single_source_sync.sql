-- Uber Project - Etapa 8.2
-- Fonte única de tarifas entre Admin, Cliente, solicitação e finalização da corrida.

create extension if not exists pgcrypto;
create extension if not exists postgis;

-- =====================================================
-- Estrutura e normalização
-- =====================================================

alter table public.ride_requests
  add column if not exists fare_snapshot jsonb;

alter table public.rides
  add column if not exists fare_snapshot jsonb;

-- Os campos base/per km/per minuto já são específicos por categoria.
-- Corrige somente os multiplicadores legados ainda iguais ao seed antigo,
-- sem sobrescrever multiplicadores personalizados pelo administrador.
update public.fare_category_settings
set rate_multiplier = 1.00,
    minimum_multiplier = 1.00,
    updated_at = now()
where (category_code = 'x_moto' and rate_multiplier = .68 and minimum_multiplier = .68)
   or (category_code = 'x_compact' and rate_multiplier = 1.00 and minimum_multiplier = 1.00)
   or (category_code = 'x_comfort' and rate_multiplier = 1.28 and minimum_multiplier = 1.20)
   or (category_code = 'x_premium' and rate_multiplier = 1.65 and minimum_multiplier = 1.45)
   or (category_code = 'x_xl' and rate_multiplier = 1.95 and minimum_multiplier = 1.70);

create or replace function public.normalize_vehicle_category(p_category text)
returns text
language sql
immutable
as $$
  select case lower(trim(coalesce(p_category, '')))
    when 'moto' then 'x_moto'
    when 'x_moto' then 'x_moto'
    when 'uberx' then 'x_compact'
    when 'x' then 'x_compact'
    when 'compact' then 'x_compact'
    when 'x_compact' then 'x_compact'
    when 'comfort' then 'x_comfort'
    when 'x_comfort' then 'x_comfort'
    when 'black' then 'x_premium'
    when 'x_black' then 'x_premium'
    when 'premium' then 'x_premium'
    when 'x_premium' then 'x_premium'
    when 'xl' then 'x_xl'
    when 'x_xl' then 'x_xl'
    else 'x_compact'
  end;
$$;

update public.ride_requests
set vehicle_category = public.normalize_vehicle_category(vehicle_category)
where vehicle_category is distinct from public.normalize_vehicle_category(vehicle_category);

update public.rides
set vehicle_category = public.normalize_vehicle_category(vehicle_category)
where vehicle_category is distinct from public.normalize_vehicle_category(vehicle_category);

update public.vehicle_categories
set active = false,
    updated_at = now()
where code = 'x_black';

-- Mantém updated_at confiável para Realtime/cache do aplicativo.
drop trigger if exists trg_vehicle_categories_updated_at on public.vehicle_categories;
create trigger trg_vehicle_categories_updated_at
before update on public.vehicle_categories
for each row execute function public.set_updated_at();

drop trigger if exists trg_fare_category_settings_updated_at on public.fare_category_settings;
create trigger trg_fare_category_settings_updated_at
before update on public.fare_category_settings
for each row execute function public.set_updated_at();

-- =====================================================
-- Motor único de cálculo por categoria
-- =====================================================

create or replace function public.calculate_category_fare(
  p_category text,
  p_distance_km numeric,
  p_duration_min integer,
  p_pickup_lat double precision default null,
  p_pickup_lng double precision default null,
  p_city text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  v_category text := public.normalize_vehicle_category(p_category);
  v_category_row public.vehicle_categories;
  v_fare public.fare_category_settings;
  v_legacy public.fare_settings;
  v_distance numeric(10,2) := greatest(.10, coalesce(p_distance_km, .10));
  v_duration integer := greatest(1, coalesce(p_duration_min, 1));
  v_base_fare numeric(12,2);
  v_price_per_km numeric(12,2);
  v_price_per_minute numeric(12,2);
  v_minimum_fare numeric(12,2);
  v_rate_multiplier numeric(10,4);
  v_minimum_multiplier numeric(10,4);
  v_region_multiplier numeric(10,4) := 1.00;
  v_region_id uuid;
  v_region_name text;
  v_platform_fee_percent numeric(5,2) := 15.00;
  v_subtotal numeric(12,2);
  v_effective_minimum numeric(12,2);
  v_price numeric(12,2);
begin
  select * into v_category_row
  from public.vehicle_categories
  where code = v_category
    and active = true
  limit 1;

  if not found then
    raise exception 'Categoria de veículo indisponível: %', v_category;
  end if;

  select * into v_fare
  from public.fare_category_settings
  where category_code = v_category
    and active = true
  limit 1;

  if not found then
    raise exception 'Tarifa não configurada para a categoria %.', v_category_row.name;
  end if;

  select * into v_legacy
  from public.fare_settings
  where active = true
    and (p_city is null or city = p_city)
  order by created_at desc
  limit 1;

  v_base_fare := greatest(0, coalesce(v_fare.base_fare, v_legacy.base_fare, 5.00));
  v_price_per_km := greatest(0, coalesce(v_fare.price_per_km, v_legacy.price_per_km, 2.00));
  v_price_per_minute := greatest(0, coalesce(v_fare.price_per_minute, v_legacy.price_per_minute, .30));
  v_minimum_fare := greatest(0, coalesce(v_fare.minimum_fare, v_legacy.minimum_fare, 8.00));
  v_rate_multiplier := greatest(.01, coalesce(v_fare.rate_multiplier, 1.00));
  v_minimum_multiplier := greatest(.01, coalesce(v_fare.minimum_multiplier, 1.00));

  select coalesce(pos.platform_fee_percent, v_legacy.platform_fee_percent, 15.00)
  into v_platform_fee_percent
  from (select 1) seed
  left join public.platform_operation_settings pos on pos.id = 1;

  if p_pickup_lat is not null and p_pickup_lng is not null then
    select sr.id, sr.name, greatest(.01, coalesce(sr.base_multiplier, 1.00))
      into v_region_id, v_region_name, v_region_multiplier
    from public.service_regions sr
    where sr.active = true
      and (
        (sr.area is not null and st_covers(
          sr.area::geometry,
          st_setsrid(st_makepoint(p_pickup_lng, p_pickup_lat), 4326)
        ))
        or (
          sr.area is null
          and p_city is not null
          and lower(trim(sr.city)) = lower(trim(p_city))
        )
      )
    order by case when sr.area is not null then 0 else 1 end, sr.updated_at desc
    limit 1;
  elsif p_city is not null then
    select sr.id, sr.name, greatest(.01, coalesce(sr.base_multiplier, 1.00))
      into v_region_id, v_region_name, v_region_multiplier
    from public.service_regions sr
    where sr.active = true
      and lower(trim(sr.city)) = lower(trim(p_city))
    order by sr.updated_at desc
    limit 1;
  end if;

  v_region_multiplier := coalesce(v_region_multiplier, 1.00);
  v_subtotal := round((v_base_fare + v_distance * v_price_per_km + v_duration * v_price_per_minute)::numeric, 2);
  v_effective_minimum := round((v_minimum_fare * v_minimum_multiplier * v_region_multiplier)::numeric, 2);
  v_price := round((greatest(v_minimum_fare * v_minimum_multiplier, v_subtotal * v_rate_multiplier) * v_region_multiplier)::numeric, 2);

  return jsonb_build_object(
    'code', v_category_row.code,
    'name', v_category_row.name,
    'description', v_category_row.description,
    'icon', v_category_row.icon,
    'sort_order', v_category_row.sort_order,
    'distance_km', v_distance,
    'duration_min', v_duration,
    'base_fare', v_base_fare,
    'price_per_km', v_price_per_km,
    'price_per_minute', v_price_per_minute,
    'configured_minimum_fare', v_minimum_fare,
    'minimum_fare', v_effective_minimum,
    'rate_multiplier', v_rate_multiplier,
    'minimum_multiplier', v_minimum_multiplier,
    'region_multiplier', v_region_multiplier,
    'region_id', v_region_id,
    'region_name', v_region_name,
    'subtotal', v_subtotal,
    'estimated_price', v_price,
    'platform_fee_percent', v_platform_fee_percent,
    'pricing_updated_at', greatest(v_fare.updated_at, v_category_row.updated_at)
  );
end;
$$;

grant execute on function public.calculate_category_fare(text, numeric, integer, double precision, double precision, text) to authenticated;

-- =====================================================
-- Opções exibidas no Cliente
-- Usa a distância/duração real do provedor de rotas quando o app enviar.
-- =====================================================

drop function if exists public.calculate_ride_options_rpc(
  double precision, double precision, double precision, double precision, text
);

create or replace function public.calculate_ride_options_rpc(
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_city text default null,
  p_distance_km numeric default null,
  p_duration_min integer default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  v_estimate jsonb;
  v_distance numeric(10,2);
  v_duration integer;
  v_options jsonb := '[]'::jsonb;
  v_category record;
  v_quote jsonb;
begin
  v_estimate := public.calculate_ride_estimate(
    p_pickup_lat,
    p_pickup_lng,
    p_destination_lat,
    p_destination_lng,
    p_city
  );

  -- Nunca aceita uma distância menor que a linha reta entre os pontos.
  v_distance := greatest(
    .10,
    (v_estimate ->> 'distance_km')::numeric,
    coalesce(p_distance_km, (v_estimate ->> 'distance_km')::numeric)
  );
  -- Mantém o tempo calculado pelo provedor de rotas, com um limite físico mínimo de 90 km/h.
  v_duration := greatest(
    1,
    ceil((v_distance / 90.0) * 60.0)::integer,
    coalesce(p_duration_min, (v_estimate ->> 'duration_min')::integer)
  );

  for v_category in
    select vc.code
    from public.vehicle_categories vc
    join public.fare_category_settings fcs
      on fcs.category_code = vc.code
     and fcs.active = true
    where vc.active = true
    order by vc.sort_order, vc.name
  loop
    v_quote := public.calculate_category_fare(
      v_category.code,
      v_distance,
      v_duration,
      p_pickup_lat,
      p_pickup_lng,
      p_city
    );
    v_options := v_options || jsonb_build_array(v_quote);
  end loop;

  return jsonb_build_object(
    'distance_km', v_distance,
    'duration_min', v_duration,
    'options', v_options,
    'generated_at', now()
  );
end;
$$;

grant execute on function public.calculate_ride_options_rpc(
  double precision, double precision, double precision, double precision, text, numeric, integer
) to authenticated;

-- =====================================================
-- Solicitação de corrida com o mesmo cálculo exibido
-- =====================================================

drop function if exists public.request_ride_rpc(
  text, double precision, double precision, text, double precision, double precision, text, text
);
drop function if exists public.request_ride_rpc(
  text, double precision, double precision, text, double precision, double precision, text, text, text
);

create or replace function public.request_ride_rpc(
  p_pickup_address text,
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_address text,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_payment_method text default 'cash',
  p_city text default null,
  p_vehicle_category text default 'x_compact',
  p_estimated_distance_km numeric default null,
  p_estimated_duration_min integer default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile public.profiles;
  v_base_estimate jsonb;
  v_quote jsonb;
  v_category text := public.normalize_vehicle_category(p_vehicle_category);
  v_distance numeric(10,2);
  v_duration integer;
  v_pickup geography(Point, 4326);
  v_destination geography(Point, 4326);
  v_request public.ride_requests;
  v_offers_count integer := 0;
  v_started timestamptz := now();
  v_expires timestamptz := now() + interval '5 minutes';
  v_search_radius numeric(8,2) := 5;
  v_meta jsonb;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_profile
  from public.profiles
  where id = v_user_id;

  if not found or v_profile.status <> 'active' then
    raise exception 'Perfil inválido ou bloqueado.';
  end if;

  if exists (
    select 1
    from public.ride_requests rr
    where rr.client_id = v_user_id
      and rr.status in ('searching', 'accepted', 'driver_arriving', 'driver_arrived', 'in_progress')
  ) then
    raise exception 'Você já possui uma corrida ativa.';
  end if;

  v_base_estimate := public.calculate_ride_estimate(
    p_pickup_lat,
    p_pickup_lng,
    p_destination_lat,
    p_destination_lng,
    p_city
  );
  v_distance := greatest(
    .10,
    (v_base_estimate ->> 'distance_km')::numeric,
    coalesce(p_estimated_distance_km, (v_base_estimate ->> 'distance_km')::numeric)
  );
  v_duration := greatest(
    1,
    ceil((v_distance / 90.0) * 60.0)::integer,
    coalesce(p_estimated_duration_min, (v_base_estimate ->> 'duration_min')::integer)
  );

  v_quote := public.calculate_category_fare(
    v_category,
    v_distance,
    v_duration,
    p_pickup_lat,
    p_pickup_lng,
    p_city
  );

  select coalesce(pos.search_radius_km, 5)
  into v_search_radius
  from (select 1) seed
  left join public.platform_operation_settings pos on pos.id = 1;
  v_search_radius := coalesce(v_search_radius, 5);

  v_pickup := st_setsrid(st_makepoint(p_pickup_lng, p_pickup_lat), 4326)::geography;
  v_destination := st_setsrid(st_makepoint(p_destination_lng, p_destination_lat), 4326)::geography;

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
    fare_snapshot,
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
    v_distance,
    v_duration,
    (v_quote ->> 'estimated_price')::numeric,
    coalesce(nullif(p_payment_method, ''), 'cash'),
    v_category,
    v_quote,
    v_started,
    v_expires,
    v_search_radius,
    'searching'
  ) returning * into v_request;

  v_offers_count := public.create_nearby_driver_offers(v_request.id, 12);
  select * into v_request from public.ride_requests where id = v_request.id;
  v_meta := public.ride_search_meta_json(v_request.search_started_at, v_request.search_expires_at);

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'estimate', v_quote,
    'offers_count', coalesce(v_offers_count, 0)
  ) || v_meta;
end;
$$;

grant execute on function public.request_ride_rpc(
  text, double precision, double precision, text, double precision, double precision, text, text, text, numeric, integer
) to authenticated;

-- Copia automaticamente o snapshot para a corrida aceita, sem duplicar a RPC de aceite.
create or replace function public.copy_ride_fare_snapshot()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.fare_snapshot is null and new.ride_request_id is not null then
    select rr.fare_snapshot
      into new.fare_snapshot
    from public.ride_requests rr
    where rr.id = new.ride_request_id;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_rides_copy_fare_snapshot on public.rides;
create trigger trg_rides_copy_fare_snapshot
before insert on public.rides
for each row execute function public.copy_ride_fare_snapshot();

-- Preenche snapshots de solicitações/corridas existentes quando possível.
update public.ride_requests rr
set fare_snapshot = public.calculate_category_fare(
      rr.vehicle_category,
      greatest(.10, coalesce(rr.estimated_distance_km, .10)),
      greatest(1, coalesce(rr.estimated_duration_min, 1)),
      rr.pickup_lat,
      rr.pickup_lng,
      null
    )
where rr.fare_snapshot is null
  and exists (
    select 1
    from public.fare_category_settings fcs
    join public.vehicle_categories vc on vc.code = fcs.category_code
    where fcs.category_code = public.normalize_vehicle_category(rr.vehicle_category)
      and fcs.active = true
      and vc.active = true
  );

update public.rides r
set fare_snapshot = rr.fare_snapshot
from public.ride_requests rr
where r.ride_request_id = rr.id
  and r.fare_snapshot is null
  and rr.fare_snapshot is not null;

-- =====================================================
-- Finalização usa o mesmo snapshot da solicitação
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
begin
  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  limit 1;

  if not found then raise exception 'Motorista não encontrado.'; end if;

  select * into v_ride
  from public.rides
  where id = p_ride_id
  for update;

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

  -- A trilha GPS e o tempo de servidor têm prioridade sobre valores enviados pelo app.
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

grant execute on function public.finish_ride_rpc(uuid, numeric, integer) to authenticated;

-- =====================================================
-- Realtime das tarifas para o app Cliente
-- =====================================================

-- Para que alterações de ativo -> inativo também sejam entregues pelo Realtime,
-- clientes autenticados podem ler a configuração completa. Escritas continuam exclusivas do Admin.
drop policy if exists vehicle_categories_read on public.vehicle_categories;
create policy vehicle_categories_read
on public.vehicle_categories for select
  to authenticated
  using (true);

drop policy if exists fare_category_settings_read on public.fare_category_settings;
create policy fare_category_settings_read
on public.fare_category_settings for select
  to authenticated
  using (true);

drop policy if exists service_regions_read_active_or_admin on public.service_regions;
create policy service_regions_read_active_or_admin
on public.service_regions for select
  to authenticated
  using (true);

alter table public.fare_category_settings replica identity full;
alter table public.vehicle_categories replica identity full;
alter table public.service_regions replica identity full;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = 'fare_category_settings'
    ) then
      alter publication supabase_realtime add table public.fare_category_settings;
    end if;

    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = 'vehicle_categories'
    ) then
      alter publication supabase_realtime add table public.vehicle_categories;
    end if;

    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = 'service_regions'
    ) then
      alter publication supabase_realtime add table public.service_regions;
    end if;
  end if;
end $$;

notify pgrst, 'reload schema';
