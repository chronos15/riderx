-- Rider X - diagnóstico da Etapa 10.
select
  to_regclass('public.payment_transactions') is not null as payment_transactions_ok,
  to_regclass('public.payment_webhook_events') is not null as payment_webhook_events_ok,
  to_regprocedure('public.get_ride_payment_rpc(uuid)') is not null as payment_status_rpc_ok,
  to_regprocedure('public.confirm_cash_payment_rpc(uuid)') is not null as cash_rpc_ok,
  to_regprocedure(
    'public.finish_ride_rpc(uuid,numeric,integer,double precision,double precision,text,text)'
  ) is not null as finish_audit_rpc_ok;

select
  column_name,
  data_type
from information_schema.columns
where table_schema = 'public'
  and table_name = 'rides'
  and column_name in (
    'finish_lat',
    'finish_lng',
    'distance_to_destination_m',
    'early_finish',
    'finish_reason_code',
    'finish_reason_text',
    'payment_error',
    'refunded_at'
  )
order by column_name;

select
  provider,
  method,
  status,
  count(*) as transactions,
  coalesce(sum(amount), 0) as amount
from public.payment_transactions
group by provider, method, status
order by provider, method, status;
