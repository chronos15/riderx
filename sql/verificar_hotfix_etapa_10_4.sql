select
  count(*) filter (
    where enabled
      and payment_timing = 'postpaid'
      and payment_channel = 'online'
  ) as capacidades_pos_online_ativas
from public.driver_payment_capabilities;

select
  trigger_name,
  event_object_table
from information_schema.triggers
where trigger_name in (
  'trg_reject_postpaid_online_request',
  'trg_reject_postpaid_online_ride',
  'trg_reject_postpaid_online_driver_capability'
)
order by trigger_name;

