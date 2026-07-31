-- Rider X - verificação da Etapa 10.2

select
  table_name,
  column_name,
  data_type
from information_schema.columns
where table_schema = 'public'
  and (
    (table_name in ('ride_requests', 'rides') and column_name in (
      'payment_method', 'payment_timing', 'payment_channel',
      'payment_confirmation_mode', 'payment_confirmed_by',
      'payment_confirmed_at'
    ))
    or
    (table_name = 'payment_transactions' and column_name in (
      'payment_timing', 'payment_channel', 'confirmation_source',
      'confirmed_by', 'receipt_reference', 'payment_purpose'
    ))
  )
order by table_name, column_name;

select
  routine_name
from information_schema.routines
where routine_schema = 'public'
  and routine_name in (
    'driver_accepts_payment_option',
    'get_driver_payment_capabilities_rpc',
    'save_driver_payment_capabilities_rpc',
    'confirm_driver_payment_rpc',
    'request_ride_rpc'
  )
order by routine_name;

select
  d.id as driver_id,
  count(*) filter (where c.enabled) as enabled_combinations,
  count(*) as registered_combinations
from public.drivers d
left join public.driver_payment_capabilities c on c.driver_id = d.id
group by d.id
order by d.id;

-- Deve retornar zero.
select count(*) as incompatible_pending_offers
from public.ride_offers ro
join public.ride_requests rr on rr.id = ro.ride_request_id
where ro.status = 'pending'
  and not public.driver_accepts_payment_option(
    ro.driver_id,
    rr.payment_method,
    rr.payment_timing,
    rr.payment_channel
  );

select
  method,
  payment_timing,
  payment_channel,
  confirmation_source,
  status,
  count(*) as transactions
from public.payment_transactions
group by method, payment_timing, payment_channel, confirmation_source, status
order by method, payment_timing, payment_channel, confirmation_source, status;

