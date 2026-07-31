-- Rider X - verificacao somente leitura da Etapa 10.1

select
  count(*) filter (where status = 'awaiting_payment') as aguardando_pagamento,
  count(*) filter (where status = 'searching' and payment_status = 'paid') as buscando_apos_pagamento,
  count(*) filter (
    where status = 'searching'
      and payment_method in ('pix', 'card')
      and payment_status <> 'paid'
  ) as buscas_online_sem_pagamento
from public.ride_requests;

select
  status,
  count(*) as quantidade,
  coalesce(sum(amount), 0) as valor_original,
  coalesce(sum(refunded_amount), 0) as valor_estornado,
  coalesce(sum(retained_amount), 0) as valor_retido
from public.payment_transactions
group by status
order by status;

select
  rr.id as ride_request_id,
  rr.status as request_status,
  rr.payment_method,
  rr.payment_status,
  rr.estimated_price,
  rr.cancellation_fee,
  rr.payment_refunded_amount,
  rr.payment_retained_amount,
  pt.status as transaction_status,
  pt.amount,
  pt.refunded_amount,
  pt.retained_amount,
  pt.provider_payment_id
from public.ride_requests rr
left join lateral (
  select *
  from public.payment_transactions item
  where item.ride_request_id = rr.id
  order by item.created_at desc
  limit 1
) pt on true
where rr.payment_method in ('pix', 'card')
order by rr.created_at desc
limit 30;

select
  routine_name
from information_schema.routines
where routine_schema = 'public'
  and routine_name in (
    'activate_paid_ride_request_rpc',
    'get_request_payment_rpc',
    'get_my_active_ride_rpc',
    'request_ride_rpc',
    'cancel_ride_secure_rpc'
  )
order by routine_name;
