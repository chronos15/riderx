select proname
from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in (
    'get_cancel_options_rpc','cancel_ride_secure_rpc','list_trusted_contacts_rpc',
    'create_ride_share_token_rpc','get_shared_ride_rpc','create_safety_incident_rpc',
    'admin_cancel_ride_secure_rpc','admin_safety_overview_rpc'
  )
order by proname;

select table_name
from information_schema.tables
where table_schema='public'
  and table_name in ('ride_cancellations','trusted_contacts','ride_share_tokens','safety_incidents','ride_safety_settings')
order by table_name;
