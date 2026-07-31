-- Verificador estrutural das Etapas 8.3 e 8.4.

select table_name
from information_schema.tables
where table_schema='public'
  and table_name in ('platform_operation_settings','service_regions','service_region_categories')
order by table_name;

select table_name,column_name,data_type
from information_schema.columns
where table_schema='public'
  and (
    (table_name='platform_operation_settings' and column_name in ('offer_timeout_seconds','search_timeout_minutes','location_update_seconds','platform_fee_percent','cancellation_fee','cancellation_arrived_fee','cancellation_grace_minutes'))
    or (table_name='service_regions' and column_name in ('geojson','area','base_multiplier','search_radius_km_override','offer_timeout_seconds_override','platform_fee_percent_override'))
    or (table_name='ride_requests' and column_name in ('service_region_id','operation_snapshot'))
    or (table_name='rides' and column_name in ('service_region_id','operation_snapshot'))
    or (table_name='ride_offers' and column_name in ('visible_until','visible_duration_seconds'))
  )
order by table_name,column_name;

select routine_name
from information_schema.routines
where routine_schema='public'
  and routine_name in (
    'find_service_region','operation_config_for_region','get_public_operation_config_rpc',
    'check_route_serviceability','check_route_serviceability_rpc','calculate_ride_options_rpc',
    'request_ride_rpc','ride_search_radius_for_request','dynamic_ride_search_meta',
    'refresh_driver_dynamic_offers_rpc','snooze_driver_offer_dynamic_rpc',
    'admin_upsert_service_region_rpc','admin_delete_service_region_rpc'
  )
order by routine_name;

select schemaname,tablename,policyname
from pg_policies
where schemaname='public'
  and tablename in ('platform_operation_settings','service_regions','service_region_categories')
order by tablename,policyname;

select pos.* from public.platform_operation_settings pos where id=1;

select sr.id,sr.name,sr.city,sr.state,sr.active,sr.base_multiplier,
       sr.area is not null as has_polygon,
       count(src.category_code) filter(where src.active) as active_categories
from public.service_regions sr
left join public.service_region_categories src on src.region_id=sr.id
group by sr.id
order by sr.name;

select public.operation_config_for_region(null) as global_effective_config;
