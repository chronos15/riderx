-- Execute depois da migration 018.
select to_regclass('public.notification_preferences') as notification_preferences,
       to_regclass('public.push_device_tokens') as push_device_tokens,
       to_regclass('public.push_notification_logs') as push_notification_logs;

select proname
from pg_proc
where proname in (
  'get_notification_preferences_rpc',
  'save_notification_preferences_rpc',
  'register_push_token_rpc',
  'unregister_push_token_rpc'
)
order by proname;

select tablename, rowsecurity
from pg_tables
where schemaname='public'
  and tablename in ('notification_preferences','push_device_tokens','push_notification_logs')
order by tablename;

select schemaname, tablename, policyname, cmd
from pg_policies
where schemaname='public'
  and tablename in ('notification_preferences','push_device_tokens','push_notification_logs')
order by tablename, policyname;

select app_type, platform, active, count(*) as devices
from public.push_device_tokens
group by app_type, platform, active
order by app_type, platform, active desc;

select event_type, status, count(*) as deliveries
from public.push_notification_logs
group by event_type, status
order by event_type, status;
