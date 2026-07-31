select table_name
from information_schema.tables
where table_schema='public'
  and table_name in ('platform_operation_settings','service_regions','vehicle_categories','fare_category_settings')
order by table_name;

select routine_name
from information_schema.routines
where routine_schema='public'
  and routine_name in (
    'admin_dashboard_v2_rpc',
    'admin_list_drivers_rpc',
    'admin_list_clients_rpc',
    'admin_review_driver_rpc',
    'admin_set_user_status_rpc',
    'admin_get_ride_detail_rpc',
    'admin_update_ticket_rpc'
  )
order by routine_name;

select code,name,active from public.vehicle_categories order by sort_order;
select * from public.platform_operation_settings;
