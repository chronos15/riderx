-- Rider X 10.45 - verificações pós-deploy (somente leitura)
select column_name, data_type
from information_schema.columns
where table_schema = 'public'
  and table_name = 'platform_operation_settings'
  and column_name like 'driver_wallet_%'
order by column_name;

select table_name, row_security
from information_schema.tables
where table_schema = 'public'
  and table_name in ('driver_wallets','driver_wallet_entries','driver_wallet_topups')
order by table_name;

select proname
from pg_proc join pg_namespace n on n.oid = pg_proc.pronamespace
where n.nspname = 'public'
  and proname in (
    'get_my_driver_wallet_rpc',
    'create_driver_wallet_topup_rpc',
    'settle_driver_wallet_topup_rpc',
    'apply_driver_wallet_recovery_rpc',
    'reverse_driver_wallet_recovery_rpc',
    'admin_adjust_driver_wallet_rpc'
  )
order by proname;

select status, count(*) as wallets, round(sum(greatest(0, -balance)), 2) as debt
from public.driver_wallets
group by status
order by status;

-- Deve iniciar desativada e sem corte até a ativação explícita.
select
  driver_wallet_enabled,
  driver_wallet_activated_at,
  driver_wallet_warning_limit,
  driver_wallet_negative_limit,
  driver_wallet_auto_recovery
from public.platform_operation_settings
where id = 1;

-- Esperado: zero linhas.
select source_key, count(*)
from public.driver_wallet_entries
group by source_key
having count(*) > 1;

-- Esperado: zero linhas.
select id, ride_id, gross_amount, debt_recovered_amount, debt_recovery_reversed_amount, amount
from public.driver_transfers
where debt_recovered_amount > gross_amount + 0.01
   or debt_recovery_reversed_amount > debt_recovered_amount + 0.01
   or amount < 0;

-- Esperado: zero linhas. Um topup pago sempre deve possuir lançamento no razão.
select t.id, t.driver_id, t.amount, t.paid_at
from public.driver_wallet_topups t
left join public.driver_wallet_entries e
  on e.source_key = 'driver-wallet-topup:' || t.id::text
where t.status = 'paid' and e.id is null;
