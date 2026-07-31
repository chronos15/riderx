-- Verificação da Etapa 8.2

select
  to_regprocedure('public.calculate_category_fare(text,numeric,integer,double precision,double precision,text)') is not null as calculate_category_fare_ok,
  to_regprocedure('public.calculate_ride_options_rpc(double precision,double precision,double precision,double precision,text,numeric,integer)') is not null as calculate_ride_options_ok,
  to_regprocedure('public.request_ride_rpc(text,double precision,double precision,text,double precision,double precision,text,text,text,numeric,integer)') is not null as request_ride_ok,
  to_regprocedure('public.finish_ride_rpc(uuid,numeric,integer)') is not null as finish_ride_ok;

select
  exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'ride_requests' and column_name = 'fare_snapshot'
  ) as ride_requests_snapshot_ok,
  exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'rides' and column_name = 'fare_snapshot'
  ) as rides_snapshot_ok;

select
  vc.code,
  vc.name,
  vc.active,
  fcs.base_fare,
  fcs.price_per_km,
  fcs.price_per_minute,
  fcs.minimum_fare,
  fcs.rate_multiplier,
  fcs.minimum_multiplier,
  fcs.active as fare_active
from public.vehicle_categories vc
left join public.fare_category_settings fcs on fcs.category_code = vc.code
where vc.code in ('x_moto','x_compact','x_comfort','x_premium','x_xl','x_black')
order by vc.sort_order, vc.code;

-- Exemplo de cálculo com 8 km e 18 minutos.
select public.calculate_ride_options_rpc(
  -20.3155, -40.3128,
  -20.2976, -40.2958,
  null,
  8.00,
  18
) as sample_options;


select
  tablename,
  exists (
    select 1
    from pg_publication_tables ppt
    where ppt.pubname = 'supabase_realtime'
      and ppt.schemaname = 'public'
      and ppt.tablename = expected.tablename
  ) as realtime_ok
from (values
  ('fare_category_settings'::text),
  ('vehicle_categories'::text),
  ('service_regions'::text)
) expected(tablename);

select tablename, policyname, roles, cmd, qual
from pg_policies
where schemaname = 'public'
  and policyname in (
    'fare_category_settings_read',
    'vehicle_categories_read',
    'service_regions_read_active_or_admin'
  )
order by tablename, policyname;
