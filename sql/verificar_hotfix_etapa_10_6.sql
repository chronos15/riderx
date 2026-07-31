-- Deve retornar exatamente uma função.
select
  n.nspname as schema_name,
  p.proname as function_name,
  pg_get_function_identity_arguments(p.oid) as arguments
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname = 'change_pending_ride_payment_rpc';

-- Não deve retornar linhas: somente service_role pode executar a troca.
select grantee, privilege_type
from information_schema.routine_privileges
where routine_schema = 'public'
  and routine_name = 'change_pending_ride_payment_rpc'
  and grantee in ('anon', 'authenticated');

-- Lista tentativas canceladas por troca, sem expor payload do provedor.
select
  id,
  ride_request_id,
  method,
  status,
  status_detail,
  created_at,
  updated_at
from public.payment_transactions
where status_detail =
  'Tentativa cancelada para troca da forma de pagamento.'
order by updated_at desc
limit 20;
