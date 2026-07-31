-- Uber Clone MVP - Etapa 2 Hotfix
-- Corrige erro: function uuid_generate_v4() does not exist
-- Também cria tarifa padrão caso ainda não exista nenhuma ativa.

create extension if not exists "uuid-ossp";
create extension if not exists postgis;

insert into public.fare_settings (
  city,
  base_fare,
  price_per_km,
  price_per_minute,
  minimum_fare,
  platform_fee_percent,
  search_radius_km,
  active,
  created_at,
  updated_at
)
select
  'Padrão',
  6.50,
  2.35,
  0.45,
  12.00,
  15.00,
  5.00,
  true,
  now(),
  now()
where not exists (
  select 1
  from public.fare_settings
  where active = true
);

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
    and (p_city is null or city = p_city or city = 'Padrão')
  order by
    case when p_city is not null and city = p_city then 0 else 1 end,
    created_at desc
  limit 1;

  if not found then
    -- Fallback sem uuid_generate_v4(), para não depender da extensão dentro do search_path da função.
    select
      null::uuid as id,
      'Padrão'::text as city,
      6.50::numeric as base_fare,
      2.35::numeric as price_per_km,
      0.45::numeric as price_per_minute,
      12.00::numeric as minimum_fare,
      15.00::numeric as platform_fee_percent,
      5.00::numeric as search_radius_km,
      true::boolean as active,
      now()::timestamptz as created_at,
      now()::timestamptz as updated_at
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

notify pgrst, 'reload schema';
