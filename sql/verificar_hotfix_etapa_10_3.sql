-- Rider X - verificacao do hotfix de pagamento legado.
-- Execute no SQL Editor depois do `npx supabase db push`.

select
  exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'rides'
      and column_name = 'client_payment_dismissed_at'
  ) as coluna_saida_segura_ok,
  to_regprocedure('public.dismiss_completed_payment_rpc(uuid)') is not null
    as rpc_saida_segura_ok,
  to_regprocedure('public.get_ride_payment_rpc(uuid)') is not null
    as rpc_consulta_pagamento_ok,
  to_regprocedure('public.get_my_active_ride_rpc()') is not null
    as rpc_restauracao_ok;

select
  count(*) filter (
    where r.status = 'completed'
      and coalesce(r.payment_status, 'pending') not in (
        'paid', 'refunded', 'partially_refunded', 'charged_back'
      )
  ) as corridas_concluidas_com_pendencia,
  count(*) filter (
    where r.client_payment_dismissed_at is not null
  ) as pendencias_removidas_da_home,
  count(*) filter (
    where coalesce(pt.has_approved, false)
      and coalesce(r.payment_status, 'pending') <> 'paid'
  ) as pagamentos_aprovados_aguardando_reconciliacao
from public.rides r
left join lateral (
  select bool_or(status = 'approved') as has_approved
  from public.payment_transactions
  where ride_id = r.id
     or ride_request_id = r.ride_request_id
) pt on true;
