select
  to_regclass('public.driver_public_locations') as tabela_frota_publica,
  exists (
    select 1 from information_schema.columns
    where table_schema = 'public'
      and table_name = 'drivers'
      and column_name = 'current_bearing'
  ) as coluna_bearing_criada,
  exists (
    select 1 from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname = 'update_driver_location_rpc'
      and p.pronargs = 3
  ) as rpc_localizacao_com_bearing,
  exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'driver_public_locations'
  ) as realtime_frota_ativo;

select driver_id, vehicle_type, is_online, lat, lng, bearing, last_location_at
from public.driver_public_locations
order by last_location_at desc nulls last
limit 20;
