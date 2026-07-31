-- Rider X 10.41 — checks somente leitura após publicar a migration 039.
-- Todos os itens devem existir antes da publicação dos aplicativos.

select
  p.proname as function_name,
  p.prosecdef as security_definer
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'is_trusted_write_context',
    'protect_profile_sensitive_fields',
    'protect_driver_insert',
    'protect_driver_sensitive_fields',
    'mark_driver_identity_review_pending',
    'protect_vehicle_review_fields',
    'protect_document_review_fields',
    'admin_review_vehicle_rpc',
    'admin_review_document_rpc',
    'admin_set_user_role_rpc',
    'dev_approve_current_driver_rpc'
  )
order by p.proname;

select
  c.relname as table_name,
  t.tgname as trigger_name,
  t.tgenabled
from pg_trigger t
join pg_class c on c.oid = t.tgrelid
join pg_namespace n on n.oid = c.relnamespace
where not t.tgisinternal
  and n.nspname = 'public'
  and t.tgname in (
    'trg_protect_profile_sensitive_fields',
    'trg_protect_driver_insert',
    'trg_protect_driver_sensitive_fields',
    'trg_driver_identity_review_pending',
    'trg_protect_vehicle_review_fields',
    'trg_protect_document_review_fields'
  )
order by c.relname, t.tgname;

select id, allow_test_mode, updated_at
from public.platform_operation_settings
where id = 1;

select role, status, count(*) as total
from public.profiles
group by role, status
order by role, status;

select approval_status, is_online, count(*) as total
from public.drivers
group by approval_status, is_online
order by approval_status, is_online;
