-- Verificação rápida da busca expandida.
select
  proname as funcao,
  pg_get_function_identity_arguments(p.oid) as argumentos
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and proname in (
    'ride_search_radius_km',
    'ride_search_meta_json',
    'create_nearby_driver_offers',
    'retry_search_drivers_for_my_active_ride_rpc',
    'expire_my_active_ride_rpc',
    'refresh_driver_available_offers_rpc',
    'request_ride_rpc'
  )
order by proname;

select
  column_name,
  data_type,
  column_default
from information_schema.columns
where table_schema = 'public'
  and table_name = 'ride_requests'
  and column_name in ('search_started_at', 'search_expires_at', 'search_radius_km')
order by column_name;

select
  id,
  status,
  search_started_at,
  search_expires_at,
  search_radius_km,
  created_at
from public.ride_requests
order by created_at desc
limit 5;
