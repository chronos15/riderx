select routine_name
from information_schema.routines
where routine_schema = 'public'
  and routine_name in (
    'mark_driver_arrived_rpc','start_ride_rpc','finish_ride_rpc',
    'get_my_active_ride_rpc','get_driver_active_ride_rpc','get_ride_timeline_rpc'
  )
order by routine_name;

select column_name, data_type
from information_schema.columns
where table_schema = 'public'
  and table_name = 'rides'
  and column_name in ('boarding_code','driver_arrived_at','boarding_confirmed_at','actual_distance_km','actual_duration_min');

select tablename
from pg_tables
where schemaname = 'public' and tablename = 'ride_status_events';
