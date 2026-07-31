-- Rider X - verificação da Etapa 10.20

-- Deve retornar zero solicitações ativas com combinação descontinuada.
select count(*) as active_invalid_payment_combinations
from public.ride_requests
where status in ('awaiting_payment','searching','accepted','driver_arriving')
  and not (
    (payment_channel = 'online' and payment_timing = 'prepaid' and payment_method in ('pix','card'))
    or
    (payment_channel = 'physical' and payment_timing = 'postpaid' and payment_method in ('pix','card','cash'))
  );

-- Contas Connect e situação de liberação para repasses.
select onboarding_status, transfers_enabled, payouts_enabled, count(*)
from public.driver_connect_accounts
group by onboarding_status, transfers_enabled, payouts_enabled
order by onboarding_status;

-- Repasses por situação.
select status, count(*) as quantity,
       round(coalesce(sum(amount),0),2) as amount,
       round(coalesce(sum(reversed_amount),0),2) as reversed_amount
from public.driver_transfers
group by status
order by status;

-- Nenhuma transação nova deve usar Mercado Pago. Linhas antigas permanecem só
-- para auditoria; pendentes antigas devem estar canceladas.
select provider, status, count(*)
from public.payment_transactions
group by provider, status
order by provider, status;

select count(*) as pending_mercado_pago_transactions
from public.payment_transactions
where provider = 'mercado_pago'
  and status in ('pending','in_process');

select count(*) as legacy_mercado_pago_history
from public.payment_transactions
where provider = 'mercado_pago';

-- Conferência: o repasse deve ser exatamente o ganho calculado do motorista.
select t.ride_id, t.status, t.amount as transferred_amount,
       r.driver_earning, r.platform_fee, r.final_price,
       round(t.amount - r.driver_earning, 2) as difference
from public.driver_transfers t
join public.rides r on r.id = t.ride_id
where abs(t.amount - r.driver_earning) > 0.01
order by t.created_at desc;
