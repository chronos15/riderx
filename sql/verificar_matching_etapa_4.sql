-- Verificação rápida do backend da Etapa 4
select routine_name
from information_schema.routines
where routine_schema = 'public'
  and routine_name in (
    'request_ride_rpc',
    'retry_search_drivers_for_my_active_ride_rpc',
    'refresh_driver_available_offers_rpc',
    'create_nearby_driver_offers',
    'calculate_ride_options_rpc'
  )
order by routine_name;

select code, name, active
from public.vehicle_categories
order by sort_order;

select category_code, rate_multiplier, minimum_multiplier, active
from public.fare_category_settings
order by category_code;

-- Ajuda a diagnosticar por que uma corrida não chegou ao motorista.
select
  d.id as driver_id,
  p.name as driver_name,
  d.approval_status,
  d.is_online,
  d.current_lat,
  d.current_lng,
  d.last_location_at
from public.drivers d
left join public.profiles p on p.id = d.user_id
order by d.updated_at desc
limit 10;

select
  rr.id as ride_request_id,
  rr.status,
  rr.pickup_address,
  rr.vehicle_category,
  rr.estimated_price,
  rr.created_at,
  count(ro.id) as offers
from public.ride_requests rr
left join public.ride_offers ro on ro.ride_request_id = rr.id
where rr.created_at > now() - interval '2 hours'
group by rr.id
order by rr.created_at desc;
