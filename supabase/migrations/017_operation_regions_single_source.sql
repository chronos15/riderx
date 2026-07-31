-- RiderX / Uber Project - Etapas 8.3 e 8.4
-- Configuracoes operacionais e regioes como fonte unica para Admin, Cliente e Motorista.

create extension if not exists pgcrypto;
create extension if not exists postgis;

-- =====================================================
-- Estrutura e validacao
-- =====================================================

alter table public.platform_operation_settings
  add column if not exists cancellation_arrived_fee numeric(12,2) not null default 7,
  add column if not exists cancellation_grace_minutes integer not null default 2;

alter table public.service_regions
  add column if not exists search_radius_km_override numeric(8,2),
  add column if not exists search_radius_step_km_override numeric(8,2),
  add column if not exists max_search_radius_km_override numeric(8,2),
  add column if not exists offer_timeout_seconds_override integer,
  add column if not exists search_timeout_minutes_override integer,
  add column if not exists platform_fee_percent_override numeric(5,2),
  add column if not exists cancellation_fee_override numeric(12,2),
  add column if not exists cancellation_arrived_fee_override numeric(12,2);

alter table public.ride_requests
  add column if not exists service_region_id uuid references public.service_regions(id),
  add column if not exists operation_snapshot jsonb not null default '{}'::jsonb;

alter table public.rides
  add column if not exists service_region_id uuid references public.service_regions(id),
  add column if not exists operation_snapshot jsonb not null default '{}'::jsonb;

alter table public.ride_offers
  add column if not exists visible_until timestamptz;

create table if not exists public.service_region_categories (
  region_id uuid not null references public.service_regions(id) on delete cascade,
  category_code text not null references public.vehicle_categories(code) on update cascade on delete cascade,
  active boolean not null default true,
  fare_multiplier numeric(8,4) not null default 1 check (fare_multiplier between .01 and 20),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (region_id, category_code)
);

create index if not exists idx_region_categories_active
on public.service_region_categories(region_id, active, category_code);

create index if not exists idx_ride_requests_service_region
on public.ride_requests(service_region_id, status, created_at desc);

create or replace function public.validate_platform_operation_settings()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.search_radius_km <= 0 then raise exception 'O raio inicial deve ser maior que zero.'; end if;
  if new.search_radius_step_km <= 0 then raise exception 'A expansao do raio deve ser maior que zero.'; end if;
  if new.max_search_radius_km < new.search_radius_km then raise exception 'O raio maximo nao pode ser menor que o raio inicial.'; end if;
  if new.offer_timeout_seconds not between 5 and 120 then raise exception 'O tempo da oferta deve ficar entre 5 e 120 segundos.'; end if;
  if new.search_timeout_minutes not between 1 and 30 then raise exception 'O tempo de busca deve ficar entre 1 e 30 minutos.'; end if;
  if new.location_update_seconds not between 3 and 60 then raise exception 'A atualizacao de GPS deve ficar entre 3 e 60 segundos.'; end if;
  if new.platform_fee_percent not between 0 and 100 then raise exception 'O percentual da plataforma deve ficar entre 0 e 100.'; end if;
  if new.cancellation_fee < 0 or new.cancellation_arrived_fee < 0 then raise exception 'Taxas de cancelamento nao podem ser negativas.'; end if;
  if new.cancellation_grace_minutes not between 0 and 60 then raise exception 'A tolerancia de cancelamento deve ficar entre 0 e 60 minutos.'; end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists trg_validate_platform_operation_settings on public.platform_operation_settings;
create trigger trg_validate_platform_operation_settings
before insert or update on public.platform_operation_settings
for each row execute function public.validate_platform_operation_settings();

create or replace function public.sync_service_region_area()
returns trigger
language plpgsql
set search_path = public, extensions
as $$
begin
  if new.base_multiplier <= 0 then raise exception 'O multiplicador regional deve ser maior que zero.'; end if;
  if new.search_radius_km_override is not null and new.search_radius_km_override <= 0 then raise exception 'O raio regional deve ser maior que zero.'; end if;
  if new.search_radius_step_km_override is not null and new.search_radius_step_km_override <= 0 then raise exception 'A expansao regional deve ser maior que zero.'; end if;
  if new.max_search_radius_km_override is not null and new.search_radius_km_override is not null and new.max_search_radius_km_override < new.search_radius_km_override then raise exception 'O raio maximo regional nao pode ser menor que o inicial.'; end if;
  if new.offer_timeout_seconds_override is not null and new.offer_timeout_seconds_override not between 5 and 120 then raise exception 'O tempo regional da oferta deve ficar entre 5 e 120 segundos.'; end if;
  if new.search_timeout_minutes_override is not null and new.search_timeout_minutes_override not between 1 and 30 then raise exception 'O tempo regional de busca deve ficar entre 1 e 30 minutos.'; end if;
  if new.platform_fee_percent_override is not null and new.platform_fee_percent_override not between 0 and 100 then raise exception 'O percentual regional deve ficar entre 0 e 100.'; end if;
  if coalesce(new.cancellation_fee_override, 0) < 0 or coalesce(new.cancellation_arrived_fee_override, 0) < 0 then raise exception 'Taxas regionais nao podem ser negativas.'; end if;

  if new.geojson is null then
    new.area := null;
  else
    begin
      new.area := st_multi(st_setsrid(st_geomfromgeojson(new.geojson::text), 4326))::geography;
      if not st_isvalid(new.area::geometry) then raise exception 'O poligono da regiao e invalido.'; end if;
    exception when others then
      raise exception 'GeoJSON invalido para a regiao: %', sqlerrm;
    end;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists trg_service_region_area on public.service_regions;
create trigger trg_service_region_area
before insert or update on public.service_regions
for each row execute function public.sync_service_region_area();

create or replace function public.touch_region_category()
returns trigger language plpgsql set search_path = public as $$
begin new.updated_at := now(); return new; end;
$$;
drop trigger if exists trg_touch_region_category on public.service_region_categories;
create trigger trg_touch_region_category before update on public.service_region_categories
for each row execute function public.touch_region_category();

-- Mantem as regras de seguranca legadas sincronizadas com a fonte operacional.
create or replace function public.sync_cancellation_settings()
returns trigger language plpgsql set search_path = public as $$
begin
  update public.ride_safety_settings
     set client_arriving_grace_minutes = new.cancellation_grace_minutes,
         client_arriving_fee = new.cancellation_fee,
         client_arrived_fee = new.cancellation_arrived_fee,
         updated_at = now()
   where id = 1;
  return new;
end;
$$;
drop trigger if exists trg_sync_cancellation_settings on public.platform_operation_settings;
create trigger trg_sync_cancellation_settings
after insert or update of cancellation_fee, cancellation_arrived_fee, cancellation_grace_minutes
on public.platform_operation_settings for each row execute function public.sync_cancellation_settings();

update public.ride_safety_settings rss
set client_arriving_grace_minutes = pos.cancellation_grace_minutes,
    client_arriving_fee = pos.cancellation_fee,
    client_arrived_fee = pos.cancellation_arrived_fee,
    updated_at = now()
from public.platform_operation_settings pos
where rss.id = 1 and pos.id = 1;

-- =====================================================
-- RLS e Realtime
-- =====================================================

alter table public.service_region_categories enable row level security;

drop policy if exists region_categories_read_authenticated on public.service_region_categories;
create policy region_categories_read_authenticated
on public.service_region_categories for select to authenticated using (true);

drop policy if exists region_categories_admin_write on public.service_region_categories;
create policy region_categories_admin_write
on public.service_region_categories for all to authenticated
using (public.is_admin()) with check (public.is_admin());

alter table public.platform_operation_settings replica identity full;
alter table public.service_regions replica identity full;
alter table public.service_region_categories replica identity full;

do $$
begin
  begin alter publication supabase_realtime add table public.service_region_categories;
  exception when duplicate_object then null; when undefined_object then null; end;
end $$;

-- =====================================================
-- Resolucao de regiao e configuracao efetiva
-- =====================================================

create or replace function public.find_service_region(
  p_lat double precision,
  p_lng double precision,
  p_city text default null
)
returns public.service_regions
language sql
stable
security definer
set search_path = public, extensions
as $$
  select sr.*
  from public.service_regions sr
  where sr.active = true
    and (
      (sr.area is not null and p_lat is not null and p_lng is not null and st_covers(
        sr.area::geometry,
        st_setsrid(st_makepoint(p_lng, p_lat), 4326)
      ))
      or (sr.area is null and p_city is not null and lower(trim(sr.city)) = lower(trim(p_city)))
    )
  order by case when sr.area is not null then 0 else 1 end, sr.updated_at desc
  limit 1;
$$;

create or replace function public.operation_config_for_region(p_region_id uuid default null)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'region_id', sr.id,
    'region_name', sr.name,
    'search_radius_km', coalesce(sr.search_radius_km_override, pos.search_radius_km),
    'search_radius_step_km', coalesce(sr.search_radius_step_km_override, pos.search_radius_step_km),
    'max_search_radius_km', coalesce(sr.max_search_radius_km_override, pos.max_search_radius_km),
    'offer_timeout_seconds', coalesce(sr.offer_timeout_seconds_override, pos.offer_timeout_seconds),
    'search_timeout_minutes', coalesce(sr.search_timeout_minutes_override, pos.search_timeout_minutes),
    'location_update_seconds', pos.location_update_seconds,
    'platform_fee_percent', coalesce(sr.platform_fee_percent_override, pos.platform_fee_percent),
    'cancellation_fee', coalesce(sr.cancellation_fee_override, pos.cancellation_fee),
    'cancellation_arrived_fee', coalesce(sr.cancellation_arrived_fee_override, pos.cancellation_arrived_fee),
    'cancellation_grace_minutes', pos.cancellation_grace_minutes,
    'support_phone', pos.support_phone,
    'emergency_phone', pos.emergency_phone,
    'allow_test_mode', pos.allow_test_mode,
    'updated_at', greatest(pos.updated_at, coalesce(sr.updated_at, pos.updated_at))
  )
  from public.platform_operation_settings pos
  left join public.service_regions sr on sr.id = p_region_id
  where pos.id = 1;
$$;

create or replace function public.get_public_operation_config_rpc(
  p_lat double precision default null,
  p_lng double precision default null,
  p_city text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare v_region public.service_regions;
begin
  if p_lat is not null and p_lng is not null then
    select * into v_region from public.find_service_region(p_lat, p_lng, p_city);
  end if;
  return public.operation_config_for_region(v_region.id);
end;
$$;

create or replace function public.check_route_serviceability(
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_city text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_pickup public.service_regions;
  v_destination public.service_regions;
  v_codes jsonb := '[]'::jsonb;
  v_config jsonb;
begin
  select * into v_pickup from public.find_service_region(p_pickup_lat, p_pickup_lng, p_city);
  if v_pickup.id is null then
    return jsonb_build_object(
      'serviceable', false,
      'reason_code', 'pickup_outside_service_area',
      'message', 'Ainda nao atendemos o local de partida selecionado.',
      'pickup_region', null,
      'destination_region', null,
      'category_codes', '[]'::jsonb,
      'operation_config', public.operation_config_for_region(null)
    );
  end if;

  select * into v_destination from public.find_service_region(p_destination_lat, p_destination_lng, p_city);
  if v_destination.id is null then
    return jsonb_build_object(
      'serviceable', false,
      'reason_code', 'destination_outside_service_area',
      'message', 'O destino selecionado esta fora da nossa area de atendimento.',
      'pickup_region', jsonb_build_object('id', v_pickup.id, 'name', v_pickup.name),
      'destination_region', null,
      'category_codes', '[]'::jsonb,
      'operation_config', public.operation_config_for_region(v_pickup.id)
    );
  end if;

  select coalesce(jsonb_agg(code order by sort_order, name), '[]'::jsonb)
  into v_codes
  from (
    select vc.code, vc.sort_order, vc.name
    from public.vehicle_categories vc
    join public.fare_category_settings fcs on fcs.category_code = vc.code and fcs.active = true
    where vc.active = true
      and (
        not exists (select 1 from public.service_region_categories x where x.region_id = v_pickup.id)
        or exists (select 1 from public.service_region_categories x where x.region_id = v_pickup.id and x.category_code = vc.code and x.active)
      )
      and (
        not exists (select 1 from public.service_region_categories x where x.region_id = v_destination.id)
        or exists (select 1 from public.service_region_categories x where x.region_id = v_destination.id and x.category_code = vc.code and x.active)
      )
  ) available;

  v_config := public.operation_config_for_region(v_pickup.id);
  if jsonb_array_length(v_codes) = 0 then
    return jsonb_build_object(
      'serviceable', false,
      'reason_code', 'no_category_for_route',
      'message', 'Nao ha categorias disponiveis para esta rota no momento.',
      'pickup_region', jsonb_build_object('id', v_pickup.id, 'name', v_pickup.name),
      'destination_region', jsonb_build_object('id', v_destination.id, 'name', v_destination.name),
      'category_codes', v_codes,
      'operation_config', v_config
    );
  end if;

  return jsonb_build_object(
    'serviceable', true,
    'reason_code', null,
    'message', case when v_pickup.id = v_destination.id then 'Rota atendida em ' || v_pickup.name || '.' else 'Rota atendida entre ' || v_pickup.name || ' e ' || v_destination.name || '.' end,
    'pickup_region', jsonb_build_object('id', v_pickup.id, 'name', v_pickup.name),
    'destination_region', jsonb_build_object('id', v_destination.id, 'name', v_destination.name),
    'category_codes', v_codes,
    'operation_config', v_config
  );
end;
$$;

create or replace function public.check_route_serviceability_rpc(
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_city text default null
)
returns jsonb language sql stable security definer set search_path = public as $$
  select public.check_route_serviceability(p_pickup_lat,p_pickup_lng,p_destination_lat,p_destination_lng,p_city);
$$;

-- =====================================================
-- Tarifas e categorias filtradas por regiao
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
  v_region public.service_regions;
  v_distance numeric(10,2) := greatest(.10, coalesce(p_distance_km, .10));
  v_duration integer := greatest(1, coalesce(p_duration_min, 1));
  v_region_category_multiplier numeric(10,4) := 1;
  v_region_multiplier numeric(10,4) := 1;
  v_config jsonb;
  v_base numeric(12,2);
  v_per_km numeric(12,2);
  v_per_min numeric(12,2);
  v_minimum numeric(12,2);
  v_subtotal numeric(12,2);
  v_price numeric(12,2);
begin
  select * into v_category_row from public.vehicle_categories where code=v_category and active limit 1;
  if not found then raise exception 'Categoria de veiculo indisponivel: %', v_category; end if;
  select * into v_fare from public.fare_category_settings where category_code=v_category and active limit 1;
  if not found then raise exception 'Tarifa nao configurada para a categoria %.', v_category_row.name; end if;

  select * into v_region from public.find_service_region(p_pickup_lat,p_pickup_lng,p_city);
  if v_region.id is not null and exists (select 1 from public.service_region_categories x where x.region_id=v_region.id) then
    select x.fare_multiplier into v_region_category_multiplier
    from public.service_region_categories x
    where x.region_id=v_region.id and x.category_code=v_category and x.active;
    if not found then raise exception 'A categoria % nao esta disponivel nesta regiao.', v_category_row.name; end if;
  end if;

  v_region_multiplier := greatest(.01, coalesce(v_region.base_multiplier,1)) * greatest(.01,coalesce(v_region_category_multiplier,1));
  v_config := public.operation_config_for_region(v_region.id);
  v_base := greatest(0,coalesce(v_fare.base_fare,0));
  v_per_km := greatest(0,coalesce(v_fare.price_per_km,0));
  v_per_min := greatest(0,coalesce(v_fare.price_per_minute,0));
  v_minimum := greatest(0,coalesce(v_fare.minimum_fare,0));
  v_subtotal := round((v_base + v_distance*v_per_km + v_duration*v_per_min)::numeric,2);
  v_price := round((greatest(v_minimum*greatest(.01,coalesce(v_fare.minimum_multiplier,1)),v_subtotal*greatest(.01,coalesce(v_fare.rate_multiplier,1)))*v_region_multiplier)::numeric,2);

  return jsonb_build_object(
    'code',v_category_row.code,'name',v_category_row.name,'description',v_category_row.description,'icon',v_category_row.icon,'sort_order',v_category_row.sort_order,
    'distance_km',v_distance,'duration_min',v_duration,'base_fare',v_base,'price_per_km',v_per_km,'price_per_minute',v_per_min,
    'configured_minimum_fare',v_minimum,'minimum_fare',round((v_minimum*greatest(.01,coalesce(v_fare.minimum_multiplier,1))*v_region_multiplier)::numeric,2),
    'rate_multiplier',v_fare.rate_multiplier,'minimum_multiplier',v_fare.minimum_multiplier,'region_multiplier',v_region_multiplier,
    'region_id',v_region.id,'region_name',v_region.name,'subtotal',v_subtotal,'estimated_price',v_price,
    'platform_fee_percent',(v_config->>'platform_fee_percent')::numeric,'operation_config',v_config,
    'pricing_updated_at',greatest(v_fare.updated_at,v_category_row.updated_at,coalesce(v_region.updated_at,v_fare.updated_at))
  );
end;
$$;

drop function if exists public.calculate_ride_options_rpc(double precision,double precision,double precision,double precision,text,numeric,integer);
create or replace function public.calculate_ride_options_rpc(
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_city text default null,
  p_distance_km numeric default null,
  p_duration_min integer default null
)
returns jsonb language plpgsql stable security definer set search_path = public, extensions as $$
declare
  v_service jsonb;
  v_estimate jsonb;
  v_distance numeric(10,2);
  v_duration integer;
  v_options jsonb := '[]'::jsonb;
  v_code text;
begin
  v_service := public.check_route_serviceability(p_pickup_lat,p_pickup_lng,p_destination_lat,p_destination_lng,p_city);
  if coalesce((v_service->>'serviceable')::boolean,false) is not true then
    return v_service || jsonb_build_object('distance_km',0,'duration_min',0,'options','[]'::jsonb,'generated_at',now());
  end if;
  v_estimate := public.calculate_ride_estimate(p_pickup_lat,p_pickup_lng,p_destination_lat,p_destination_lng,p_city);
  v_distance := greatest(.10,(v_estimate->>'distance_km')::numeric,coalesce(p_distance_km,(v_estimate->>'distance_km')::numeric));
  v_duration := greatest(1,ceil((v_distance/90.0)*60.0)::integer,coalesce(p_duration_min,(v_estimate->>'duration_min')::integer));
  for v_code in select jsonb_array_elements_text(v_service->'category_codes') loop
    v_options := v_options || jsonb_build_array(public.calculate_category_fare(v_code,v_distance,v_duration,p_pickup_lat,p_pickup_lng,p_city));
  end loop;
  return v_service || jsonb_build_object('distance_km',v_distance,'duration_min',v_duration,'options',v_options,'generated_at',now());
end;
$$;

-- =====================================================
-- Solicitacao e matching com snapshots operacionais
-- =====================================================

create or replace function public.ride_search_radius_km(p_started_at timestamptz)
returns numeric language sql stable security definer set search_path = public as $$
  select least(pos.max_search_radius_km,greatest(pos.search_radius_km,pos.search_radius_km + floor(greatest(0,extract(epoch from(now()-coalesce(p_started_at,now()))))/60)::integer*pos.search_radius_step_km))::numeric
  from public.platform_operation_settings pos where id=1;
$$;

create or replace function public.ride_search_radius_for_request(p_ride_request_id uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select least(
    coalesce((rr.operation_snapshot->>'max_search_radius_km')::numeric,pos.max_search_radius_km),
    greatest(
      coalesce((rr.operation_snapshot->>'search_radius_km')::numeric,pos.search_radius_km),
      coalesce((rr.operation_snapshot->>'search_radius_km')::numeric,pos.search_radius_km)
      + floor(greatest(0,extract(epoch from(now()-coalesce(rr.search_started_at,rr.created_at,now()))))/60)::integer
        * coalesce((rr.operation_snapshot->>'search_radius_step_km')::numeric,pos.search_radius_step_km)
    )
  )::numeric
  from public.ride_requests rr cross join public.platform_operation_settings pos
  where rr.id=p_ride_request_id and pos.id=1;
$$;

create or replace function public.dynamic_ride_search_meta(p_ride_request_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select public.ride_search_meta_json(rr.search_started_at,rr.search_expires_at)
    || jsonb_build_object('search_radius_km',public.ride_search_radius_for_request(rr.id),'operation_config',rr.operation_snapshot)
  from public.ride_requests rr where rr.id=p_ride_request_id;
$$;

drop function if exists public.request_ride_rpc(text,double precision,double precision,text,double precision,double precision,text,text,text,numeric,integer);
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
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_user uuid := auth.uid();
  v_profile public.profiles;
  v_service jsonb;
  v_config jsonb;
  v_region_id uuid;
  v_category text := public.normalize_vehicle_category(p_vehicle_category);
  v_estimate jsonb;
  v_quote jsonb;
  v_distance numeric(10,2);
  v_duration integer;
  v_started timestamptz := now();
  v_request public.ride_requests;
  v_offers integer := 0;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  select * into v_profile from public.profiles where id=v_user;
  if not found or v_profile.status<>'active' then raise exception 'Perfil invalido ou bloqueado.'; end if;
  if exists(select 1 from public.ride_requests where client_id=v_user and status in ('searching','accepted','driver_arriving','driver_arrived','in_progress')) then raise exception 'Voce ja possui uma corrida ativa.'; end if;

  v_service := public.check_route_serviceability(p_pickup_lat,p_pickup_lng,p_destination_lat,p_destination_lng,p_city);
  if coalesce((v_service->>'serviceable')::boolean,false) is not true then raise exception '%', v_service->>'message'; end if;
  if not (v_service->'category_codes' ? v_category) then raise exception 'A categoria selecionada nao atende esta rota.'; end if;
  v_region_id := (v_service->'pickup_region'->>'id')::uuid;
  v_config := v_service->'operation_config';
  v_estimate := public.calculate_ride_estimate(p_pickup_lat,p_pickup_lng,p_destination_lat,p_destination_lng,p_city);
  v_distance := greatest(.10,(v_estimate->>'distance_km')::numeric,coalesce(p_estimated_distance_km,(v_estimate->>'distance_km')::numeric));
  v_duration := greatest(1,ceil((v_distance/90.0)*60.0)::integer,coalesce(p_estimated_duration_min,(v_estimate->>'duration_min')::integer));
  v_quote := public.calculate_category_fare(v_category,v_distance,v_duration,p_pickup_lat,p_pickup_lng,p_city);

  insert into public.ride_requests(
    client_id,pickup_address,pickup_lat,pickup_lng,pickup_location,destination_address,destination_lat,destination_lng,destination_location,
    estimated_distance_km,estimated_duration_min,estimated_price,payment_method,vehicle_category,fare_snapshot,
    service_region_id,operation_snapshot,search_started_at,search_expires_at,search_radius_km,status
  ) values (
    v_user,p_pickup_address,p_pickup_lat,p_pickup_lng,st_setsrid(st_makepoint(p_pickup_lng,p_pickup_lat),4326)::geography,
    p_destination_address,p_destination_lat,p_destination_lng,st_setsrid(st_makepoint(p_destination_lng,p_destination_lat),4326)::geography,
    v_distance,v_duration,(v_quote->>'estimated_price')::numeric,coalesce(nullif(p_payment_method,''),'cash'),v_category,v_quote,
    v_region_id,v_config,v_started,v_started+make_interval(mins=>(v_config->>'search_timeout_minutes')::integer),(v_config->>'search_radius_km')::numeric,'searching'
  ) returning * into v_request;

  v_offers := public.create_nearby_driver_offers(v_request.id,12);
  return jsonb_build_object('ride_request',to_jsonb(v_request),'estimate',v_quote,'serviceability',v_service,'operation_config',v_config,'offers_count',coalesce(v_offers,0))
    || public.dynamic_ride_search_meta(v_request.id);
end;
$$;

-- Ofertas passam a carregar a janela configurada na solicitacao/regiao.
create or replace function public.prepare_dynamic_ride_offer()
returns trigger language plpgsql set search_path = public as $$
declare v_seconds integer;
begin
  select coalesce((rr.operation_snapshot->>'offer_timeout_seconds')::integer,pos.offer_timeout_seconds)
  into v_seconds from public.ride_requests rr cross join public.platform_operation_settings pos
  where rr.id=new.ride_request_id and pos.id=1;
  v_seconds := greatest(5,coalesce(v_seconds,15));
  new.visible_duration_seconds := v_seconds;
  if tg_op='INSERT' or new.visible_until is null then new.visible_until := now()+make_interval(secs=>v_seconds); end if;
  return new;
end;
$$;
drop trigger if exists trg_prepare_dynamic_ride_offer on public.ride_offers;
create trigger trg_prepare_dynamic_ride_offer before insert or update of ride_request_id,status,sent_at
on public.ride_offers for each row execute function public.prepare_dynamic_ride_offer();

update public.ride_offers ro set visible_until=coalesce(ro.visible_until,ro.sent_at+make_interval(secs=>greatest(5,ro.visible_duration_seconds)));

create or replace function public.refresh_driver_dynamic_offers_rpc()
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_legacy jsonb;
  v_driver public.drivers;
  v_offers jsonb := '[]'::jsonb;
  v_config jsonb;
  v_count integer := 0;
begin
  v_legacy := public.refresh_driver_available_offers_rpc();
  select * into v_driver from public.drivers where user_id=auth.uid() limit 1;
  if v_driver.id is null then raise exception 'Cadastro de motorista nao encontrado.'; end if;
  v_config := public.operation_config_for_region((select sr.id from public.service_regions sr where sr.active and sr.area is not null and v_driver.current_lat is not null and v_driver.current_lng is not null and st_covers(sr.area::geometry,st_setsrid(st_makepoint(v_driver.current_lng,v_driver.current_lat),4326)) order by sr.updated_at desc limit 1));

  update public.ride_offers ro
     set snoozed_until=now()+make_interval(secs=>greatest(5,ro.visible_duration_seconds)),
         visible_until=now()+make_interval(secs=>greatest(10,ro.visible_duration_seconds*2)),
         offer_attempts=coalesce(ro.offer_attempts,0)+1,
         responded_at=now()
   where ro.driver_id=v_driver.id and ro.status='pending'
     and coalesce(ro.snoozed_until,'-infinity'::timestamptz)<=now()
     and coalesce(ro.visible_until,ro.sent_at+make_interval(secs=>ro.visible_duration_seconds))<=now();

  select coalesce(jsonb_agg(item order by queue_position),'[]'::jsonb),count(*)::integer
  into v_offers,v_count
  from (
    select row_number() over(order by coalesce(ro.offer_attempts,0),coalesce(ro.priority_score,0) desc,coalesce(ro.distance_to_pickup_km,9999),rr.created_at) queue_position,
      to_jsonb(ro)||jsonb_build_object('ride_requests',to_jsonb(rr),'search_meta',public.dynamic_ride_search_meta(rr.id),'queue_position',row_number() over(order by coalesce(ro.offer_attempts,0),coalesce(ro.priority_score,0) desc,coalesce(ro.distance_to_pickup_km,9999),rr.created_at),'visible_seconds',ro.visible_duration_seconds) item
    from public.ride_offers ro join public.ride_requests rr on rr.id=ro.ride_request_id
    where ro.driver_id=v_driver.id and ro.status='pending' and rr.status='searching'
      and coalesce(ro.snoozed_until,'-infinity'::timestamptz)<=now()
      and coalesce(ro.visible_until,ro.sent_at+make_interval(secs=>ro.visible_duration_seconds))>now()
      and coalesce(rr.search_expires_at,rr.created_at+interval '5 minutes')>now()
      and coalesce(ro.distance_to_pickup_km,0)<=public.ride_search_radius_for_request(rr.id)
    limit 8
  ) q;

  return jsonb_build_object('offers',v_offers,'pending_offers_count',v_count,'created_offers_count',coalesce((v_legacy->>'created_offers_count')::integer,0),'operation_config',v_config,'offer_visible_seconds',(v_config->>'offer_timeout_seconds')::integer,'message',case when v_count>0 then 'Chamada disponivel dentro da janela configurada.' else 'Procurando chamadas dentro das regioes atendidas.' end,'driver',to_jsonb(v_driver));
end;
$$;

create or replace function public.snooze_driver_offer_dynamic_rpc(p_ride_offer_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_driver public.drivers; v_offer public.ride_offers; v_seconds integer;
begin
  select * into v_driver from public.drivers where user_id=auth.uid() limit 1;
  if v_driver.id is null then raise exception 'Cadastro de motorista nao encontrado.'; end if;
  select coalesce((rr.operation_snapshot->>'offer_timeout_seconds')::integer,pos.offer_timeout_seconds)
  into v_seconds from public.ride_offers ro join public.ride_requests rr on rr.id=ro.ride_request_id cross join public.platform_operation_settings pos
  where ro.id=p_ride_offer_id and ro.driver_id=v_driver.id and pos.id=1;
  v_seconds:=greatest(5,coalesce(v_seconds,15));
  update public.ride_offers set snoozed_until=now()+make_interval(secs=>v_seconds),visible_until=now()+make_interval(secs=>v_seconds*2),offer_attempts=offer_attempts+1,responded_at=now(),priority_score=greatest(0,priority_score-25)
  where id=p_ride_offer_id and driver_id=v_driver.id and status='pending' returning * into v_offer;
  return jsonb_build_object('offer',case when v_offer.id is null then null else to_jsonb(v_offer) end,'message',case when v_offer.id is null then 'Oferta indisponivel.' else 'Oferta pausada conforme a configuracao operacional.' end);
end;
$$;

-- O aceite e bloqueado no servidor quando a janela configurada termina.
create or replace function public.assert_offer_acceptance_window()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.status='accepted' and old.status='pending' then
    if coalesce(old.snoozed_until,'-infinity'::timestamptz)>now() or coalesce(old.visible_until,old.sent_at+make_interval(secs=>old.visible_duration_seconds))<=now() then
      raise exception 'O tempo desta chamada expirou.';
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_assert_offer_acceptance_window on public.ride_offers;
create trigger trg_assert_offer_acceptance_window before update of status on public.ride_offers
for each row execute function public.assert_offer_acceptance_window();

-- Snapshot operacional acompanha a corrida aceita.
create or replace function public.copy_ride_operational_snapshot()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.ride_request_id is not null then
    select coalesce(new.service_region_id,rr.service_region_id),
           case when new.operation_snapshot='{}'::jsonb then rr.operation_snapshot else new.operation_snapshot end,
           coalesce(new.fare_snapshot,rr.fare_snapshot)
      into new.service_region_id,new.operation_snapshot,new.fare_snapshot
    from public.ride_requests rr where rr.id=new.ride_request_id;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_rides_copy_fare_snapshot on public.rides;
drop trigger if exists trg_rides_copy_operational_snapshot on public.rides;
create trigger trg_rides_copy_operational_snapshot before insert on public.rides
for each row execute function public.copy_ride_operational_snapshot();

-- Taxas de cancelamento usam o snapshot da regiao da solicitacao.
create or replace function public.get_cancel_options_rpc(
  p_ride_request_id uuid default null,
  p_ride_id uuid default null
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_user uuid:=auth.uid(); v_driver_id uuid; v_role text;
  v_request public.ride_requests; v_ride public.rides; v_status text;
  v_config jsonb; v_fee numeric(12,2):=0; v_items jsonb;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  select id into v_driver_id from public.drivers where user_id=v_user limit 1;
  if p_ride_id is not null then
    select * into v_ride from public.rides where id=p_ride_id;
    if not found then raise exception 'Corrida nao encontrada.'; end if;
    p_ride_request_id:=v_ride.ride_request_id;
  end if;
  select * into v_request from public.ride_requests where id=p_ride_request_id;
  if not found then raise exception 'Solicitacao nao encontrada.'; end if;
  if v_ride.id is null then select * into v_ride from public.rides where ride_request_id=v_request.id limit 1; end if;
  if public.is_admin() then v_role:='admin';
  elsif v_request.client_id=v_user then v_role:='client';
  elsif v_driver_id is not null and (v_request.selected_driver_id=v_driver_id or v_ride.driver_id=v_driver_id) then v_role:='driver';
  else raise exception 'Sem permissao para esta corrida.'; end if;
  v_status:=coalesce(v_ride.status,v_request.status);
  v_config:=case when v_request.operation_snapshot<>'{}'::jsonb then v_request.operation_snapshot else public.operation_config_for_region(v_request.service_region_id) end;
  if v_role='client' and v_status in ('accepted','driver_arriving') and now()>coalesce(v_request.accepted_at,now())+make_interval(mins=>coalesce((v_config->>'cancellation_grace_minutes')::integer,0)) then
    v_fee:=coalesce((v_config->>'cancellation_fee')::numeric,0);
  elsif v_role='client' and v_status='driver_arrived' then
    v_fee:=coalesce((v_config->>'cancellation_arrived_fee')::numeric,0);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('code',r.code,'title',r.title,'description',r.description,'safety_related',r.safety_related,'requires_detail',r.requires_detail,'sort_order',r.sort_order) order by r.sort_order,r.title),'[]'::jsonb)
  into v_items from public.ride_cancellation_reasons r
  where r.active and (r.actor_role='both' or r.actor_role=v_role) and v_status=any(r.allowed_statuses);
  return jsonb_build_object('actor_role',v_role,'status',v_status,'estimated_fee',v_fee,'currency','BRL','items',v_items,'operation_config',v_config);
end;
$$;

create or replace function public.cancel_ride_secure_rpc(
  p_ride_request_id uuid default null,
  p_ride_id uuid default null,
  p_reason_code text default null,
  p_reason_text text default null
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_user uuid:=auth.uid(); v_driver public.drivers; v_admin boolean:=public.is_admin(); v_role text;
  v_request public.ride_requests; v_ride public.rides; v_reason public.ride_cancellation_reasons;
  v_status text; v_config jsonb; v_fee numeric(12,2):=0; v_fee_status text:='not_applicable';
  v_cancellation public.ride_cancellations;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  select * into v_driver from public.drivers where user_id=v_user limit 1;
  if p_ride_id is not null then
    select * into v_ride from public.rides where id=p_ride_id for update;
    if not found then raise exception 'Corrida nao encontrada.'; end if;
    p_ride_request_id:=v_ride.ride_request_id;
  end if;
  select * into v_request from public.ride_requests where id=p_ride_request_id for update;
  if not found then raise exception 'Solicitacao nao encontrada.'; end if;
  if v_ride.id is null then select * into v_ride from public.rides where ride_request_id=v_request.id for update; end if;
  if v_admin then v_role:='admin';
  elsif v_request.client_id=v_user then v_role:='client';
  elsif v_driver.id is not null and (v_request.selected_driver_id=v_driver.id or v_ride.driver_id=v_driver.id) then v_role:='driver';
  else raise exception 'Sem permissao para cancelar esta corrida.'; end if;
  v_status:=coalesce(v_ride.status,v_request.status);
  if v_status in ('completed','cancelled','expired') then raise exception 'Esta corrida ja foi encerrada.'; end if;
  if v_role<>'admin' then
    select * into v_reason from public.ride_cancellation_reasons
    where code=p_reason_code and active and (actor_role='both' or actor_role=v_role) and v_status=any(allowed_statuses);
    if not found then raise exception 'Selecione um motivo valido para o estado atual da corrida.'; end if;
    if v_reason.requires_detail and nullif(trim(coalesce(p_reason_text,'')),'') is null then raise exception 'Descreva o motivo do cancelamento.'; end if;
    if v_status='in_progress' and v_reason.safety_related is not true then raise exception 'Uma corrida em andamento so pode ser interrompida por seguranca ou emergencia.'; end if;
  elsif nullif(trim(coalesce(p_reason_text,'')),'') is null then p_reason_text:='Cancelada pelo administrador.';
  end if;
  v_config:=case when v_request.operation_snapshot<>'{}'::jsonb then v_request.operation_snapshot else public.operation_config_for_region(v_request.service_region_id) end;
  if v_role='client' and v_status in ('accepted','driver_arriving') and now()>coalesce(v_request.accepted_at,now())+make_interval(mins=>coalesce((v_config->>'cancellation_grace_minutes')::integer,0)) then
    v_fee:=coalesce((v_config->>'cancellation_fee')::numeric,0);
  elsif v_role='client' and v_status='driver_arrived' then v_fee:=coalesce((v_config->>'cancellation_arrived_fee')::numeric,0); end if;
  if v_fee>0 then v_fee_status:='pending'; end if;

  update public.ride_requests set status='cancelled',cancelled_at=now(),cancel_reason=coalesce(nullif(trim(p_reason_text),''),v_reason.title,'Cancelada'),cancelled_by_user_id=v_user,cancellation_actor_role=v_role,cancellation_reason_code=p_reason_code,cancellation_fee=v_fee,cancellation_fee_status=v_fee_status,state_version=state_version+1,updated_at=now()
  where id=v_request.id returning * into v_request;
  update public.ride_offers set status='expired',responded_at=coalesce(responded_at,now()) where ride_request_id=v_request.id and status='pending';
  if v_ride.id is not null then
    update public.rides set status='cancelled',cancel_reason=coalesce(nullif(trim(p_reason_text),''),v_reason.title,'Cancelada'),cancelled_by_user_id=v_user,cancellation_actor_role=v_role,cancellation_reason_code=p_reason_code,cancellation_fee=v_fee,cancellation_fee_status=v_fee_status,safety_status=case when coalesce(v_reason.safety_related,false) then 'incident_reported' else safety_status end,emergency_active=case when coalesce(v_reason.safety_related,false) then true else emergency_active end,last_status_at=now(),state_version=state_version+1,updated_at=now()
    where id=v_ride.id returning * into v_ride;
  end if;
  insert into public.ride_cancellations(ride_id,ride_request_id,actor_user_id,actor_role,status_at_cancel,reason_code,reason_text,fee_amount,fee_status)
  values(v_ride.id,v_request.id,v_user,v_role,v_status,p_reason_code,nullif(trim(p_reason_text),''),v_fee,v_fee_status) returning * into v_cancellation;
  if v_ride.id is not null then
    insert into public.ride_status_events(ride_id,ride_request_id,actor_user_id,actor_role,previous_status,new_status,metadata)
    values(v_ride.id,v_request.id,v_user,v_role,v_status,'cancellation_details',jsonb_build_object('reason_code',p_reason_code,'reason_text',p_reason_text,'fee_amount',v_fee,'fee_status',v_fee_status,'service_region_id',v_request.service_region_id));
  end if;
  if v_role='driver' and v_driver.id is not null then update public.drivers set is_online=false,updated_at=now() where id=v_driver.id;
  elsif v_role in ('client','admin') and v_ride.driver_id is not null and v_status<>'in_progress' then update public.drivers set is_online=true,updated_at=now() where id=v_ride.driver_id; end if;
  return jsonb_build_object('ride_request',to_jsonb(v_request),'ride',case when v_ride.id is null then null else to_jsonb(v_ride) end,'cancellation',to_jsonb(v_cancellation),'operation_config',v_config);
end;
$$;

-- =====================================================
-- Admin: gravacao atomica da regiao e suas categorias
-- =====================================================

create or replace function public.admin_upsert_service_region_rpc(
  p_region jsonb,
  p_categories jsonb default '[]'::jsonb
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_region public.service_regions; v_id uuid; v_item jsonb;
begin
  if not public.is_admin() then raise exception 'Apenas administradores.'; end if;
  v_id:=nullif(p_region->>'id','')::uuid;
  if v_id is null then
    insert into public.service_regions(name,city,state,active,base_multiplier,geojson,search_radius_km_override,search_radius_step_km_override,max_search_radius_km_override,offer_timeout_seconds_override,search_timeout_minutes_override,platform_fee_percent_override,cancellation_fee_override,cancellation_arrived_fee_override)
    values(trim(p_region->>'name'),trim(p_region->>'city'),nullif(trim(p_region->>'state'),''),coalesce((p_region->>'active')::boolean,true),coalesce((p_region->>'base_multiplier')::numeric,1),p_region->'geojson',nullif(p_region->>'search_radius_km_override','')::numeric,nullif(p_region->>'search_radius_step_km_override','')::numeric,nullif(p_region->>'max_search_radius_km_override','')::numeric,nullif(p_region->>'offer_timeout_seconds_override','')::integer,nullif(p_region->>'search_timeout_minutes_override','')::integer,nullif(p_region->>'platform_fee_percent_override','')::numeric,nullif(p_region->>'cancellation_fee_override','')::numeric,nullif(p_region->>'cancellation_arrived_fee_override','')::numeric)
    returning * into v_region;
  else
    update public.service_regions set name=trim(p_region->>'name'),city=trim(p_region->>'city'),state=nullif(trim(p_region->>'state'),''),active=coalesce((p_region->>'active')::boolean,true),base_multiplier=coalesce((p_region->>'base_multiplier')::numeric,1),geojson=p_region->'geojson',search_radius_km_override=nullif(p_region->>'search_radius_km_override','')::numeric,search_radius_step_km_override=nullif(p_region->>'search_radius_step_km_override','')::numeric,max_search_radius_km_override=nullif(p_region->>'max_search_radius_km_override','')::numeric,offer_timeout_seconds_override=nullif(p_region->>'offer_timeout_seconds_override','')::integer,search_timeout_minutes_override=nullif(p_region->>'search_timeout_minutes_override','')::integer,platform_fee_percent_override=nullif(p_region->>'platform_fee_percent_override','')::numeric,cancellation_fee_override=nullif(p_region->>'cancellation_fee_override','')::numeric,cancellation_arrived_fee_override=nullif(p_region->>'cancellation_arrived_fee_override','')::numeric
    where id=v_id returning * into v_region;
    if v_region.id is null then raise exception 'Regiao nao encontrada.'; end if;
  end if;

  delete from public.service_region_categories where region_id=v_region.id;
  for v_item in select value from jsonb_array_elements(coalesce(p_categories,'[]'::jsonb)) loop
    insert into public.service_region_categories(region_id,category_code,active,fare_multiplier)
    values(v_region.id,v_item->>'category_code',coalesce((v_item->>'active')::boolean,true),coalesce((v_item->>'fare_multiplier')::numeric,1));
  end loop;
  return jsonb_build_object('region',to_jsonb(v_region),'categories',coalesce((select jsonb_agg(to_jsonb(x) order by x.category_code) from public.service_region_categories x where x.region_id=v_region.id),'[]'::jsonb));
end;
$$;

create or replace function public.admin_delete_service_region_rpc(p_region_id uuid)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Apenas administradores.'; end if;
  if exists(select 1 from public.ride_requests where service_region_id=p_region_id)
     or exists(select 1 from public.rides where service_region_id=p_region_id) then
    update public.service_regions set active=false where id=p_region_id;
    return false;
  end if;
  delete from public.service_regions where id=p_region_id;
  return found;
end;
$$;

grant execute on function public.get_public_operation_config_rpc(double precision,double precision,text) to authenticated;
grant execute on function public.check_route_serviceability_rpc(double precision,double precision,double precision,double precision,text) to authenticated;
grant execute on function public.refresh_driver_dynamic_offers_rpc() to authenticated;
grant execute on function public.snooze_driver_offer_dynamic_rpc(uuid) to authenticated;
grant execute on function public.admin_upsert_service_region_rpc(jsonb,jsonb) to authenticated;
grant execute on function public.admin_delete_service_region_rpc(uuid) to authenticated;

notify pgrst, 'reload schema';
