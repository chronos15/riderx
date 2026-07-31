-- Verifica se as RPCs principais existem e se existe tarifa ativa.
select
  n.nspname as schema,
  p.proname as function_name,
  pg_get_function_identity_arguments(p.oid) as args
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'request_ride_rpc',
    'accept_ride_rpc',
    'reject_ride_offer_rpc',
    'update_driver_location_rpc',
    'start_ride_rpc',
    'finish_ride_rpc',
    'cancel_ride_rpc',
    'calculate_ride_estimate'
  )
order by p.proname;

select * from public.fare_settings where active = true order by created_at desc limit 5;

notify pgrst, 'reload schema';
