-- Rider X - Etapa 10.46
-- Pix multigateway: Stripe permanece disponível e Asaas pode ser ativado pelo Admin.
-- Cobranças, webhooks, estornos, carteira e repasses preservam o provedor original.

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Seleção pública do provedor (credenciais permanecem somente nos Secrets).
-- ---------------------------------------------------------------------------
alter table public.platform_operation_settings
  add column if not exists pix_online_provider text not null default 'stripe',
  add column if not exists driver_wallet_pix_provider text not null default 'stripe',
  add column if not exists asaas_pix_enabled boolean not null default false,
  add column if not exists asaas_payout_enabled boolean not null default false,
  add column if not exists asaas_activated_at timestamptz;

alter table public.platform_operation_settings
  drop constraint if exists platform_operation_settings_pix_online_provider_check,
  drop constraint if exists platform_operation_settings_wallet_pix_provider_check;
alter table public.platform_operation_settings
  add constraint platform_operation_settings_pix_online_provider_check
    check (pix_online_provider in ('stripe','asaas')),
  add constraint platform_operation_settings_wallet_pix_provider_check
    check (driver_wallet_pix_provider in ('stripe','asaas'));

create or replace function public.validate_pix_gateway_settings()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.pix_online_provider = 'asaas' and not new.asaas_pix_enabled then
    raise exception 'Ative o Asaas antes de selecioná-lo como provedor Pix dos clientes.';
  end if;
  if new.driver_wallet_pix_provider = 'asaas' and not new.asaas_pix_enabled then
    raise exception 'Ative o Asaas antes de selecioná-lo para a carteira dos motoristas.';
  end if;
  if new.asaas_payout_enabled and not new.asaas_pix_enabled then
    raise exception 'Os repasses Asaas exigem o Pix Asaas ativo.';
  end if;
  if tg_op = 'INSERT' then
    new.asaas_activated_at := case when new.asaas_pix_enabled then now() else null end;
  elsif new.asaas_pix_enabled is distinct from old.asaas_pix_enabled then
    new.asaas_activated_at := case when new.asaas_pix_enabled then now() else null end;
  else
    new.asaas_activated_at := old.asaas_activated_at;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_validate_pix_gateway_settings on public.platform_operation_settings;
create trigger trg_validate_pix_gateway_settings
before insert or update of
  pix_online_provider, driver_wallet_pix_provider,
  asaas_pix_enabled, asaas_payout_enabled, asaas_activated_at
on public.platform_operation_settings
for each row execute function public.validate_pix_gateway_settings();

-- ---------------------------------------------------------------------------
-- Clientes por provedor. A tabela antiga da Stripe é preservada.
-- ---------------------------------------------------------------------------
create table if not exists public.payment_provider_customer_links (
  user_id uuid not null references public.profiles(id) on delete cascade,
  provider text not null check (provider in ('stripe','asaas')),
  provider_customer_id text not null,
  provider_environment text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, provider),
  unique (provider, provider_customer_id)
);

insert into public.payment_provider_customer_links(
  user_id, provider, provider_customer_id, provider_environment
)
select user_id, 'stripe', provider_customer_id, null
from public.payment_provider_customers
where provider = 'stripe'
on conflict (user_id, provider) do nothing;

alter table public.payment_provider_customer_links enable row level security;
revoke all on public.payment_provider_customer_links from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Metadados genéricos da cobrança.
-- ---------------------------------------------------------------------------
alter table public.payment_transactions
  add column if not exists provider_customer_id text,
  add column if not exists provider_environment text,
  add column if not exists provider_external_reference text,
  add column if not exists provider_receipt_url text,
  add column if not exists provider_end_to_end_id text;

create unique index if not exists uq_payment_transaction_provider_external_ref
  on public.payment_transactions(provider, provider_external_reference)
  where provider_external_reference is not null;

-- ---------------------------------------------------------------------------
-- Carteira: Pix pode ser Stripe ou Asaas; boleto permanece Stripe.
-- ---------------------------------------------------------------------------
alter table public.driver_wallet_topups
  drop constraint if exists driver_wallet_topups_provider_check;
alter table public.driver_wallet_topups
  add constraint driver_wallet_topups_provider_check
  check (
    (method = 'pix' and provider in ('stripe','asaas'))
    or (method = 'boleto' and provider = 'stripe')
  );
alter table public.driver_wallet_topups
  add column if not exists asaas_payment_id text unique,
  add column if not exists provider_customer_id text,
  add column if not exists provider_environment text,
  add column if not exists provider_receipt_url text,
  add column if not exists provider_creation_token text,
  add column if not exists provider_creation_started_at timestamptz;

-- ---------------------------------------------------------------------------
-- Chave usada nos repasses automáticos. Pode ser diferente do Pix físico.
-- ---------------------------------------------------------------------------
alter table public.driver_payment_settings
  add column if not exists payout_pix_enabled boolean not null default false,
  add column if not exists payout_pix_key text,
  add column if not exists payout_pix_key_type text,
  add column if not exists payout_pix_updated_at timestamptz;

alter table public.driver_payment_settings
  drop constraint if exists driver_payment_settings_payout_pix_type_check;
alter table public.driver_payment_settings
  add constraint driver_payment_settings_payout_pix_type_check
  check (payout_pix_key_type is null or payout_pix_key_type in ('CPF','CNPJ','EMAIL','PHONE','EVP'));

-- ---------------------------------------------------------------------------
-- Transferências de motorista passam a ser multigateway.
-- ---------------------------------------------------------------------------
alter table public.driver_transfers
  add column if not exists provider text not null default 'stripe',
  add column if not exists asaas_transfer_id text unique,
  add column if not exists payout_pix_key_snapshot text,
  add column if not exists payout_pix_key_type_snapshot text,
  add column if not exists provider_receipt_url text,
  add column if not exists provider_end_to_end_id text;

alter table public.driver_transfers
  drop constraint if exists driver_transfers_provider_check;
alter table public.driver_transfers
  add constraint driver_transfers_provider_check check (provider in ('stripe','asaas'));

update public.driver_transfers set provider = 'stripe' where provider is null;

-- ---------------------------------------------------------------------------
-- Preferências financeiras do motorista com chave de repasse separada.
-- ---------------------------------------------------------------------------
create or replace function public.get_driver_payment_capabilities_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_settings public.driver_payment_settings;
  v_connect public.driver_connect_accounts;
  v_platform public.platform_operation_settings;
  v_items jsonb;
begin
  select * into v_driver from public.drivers where user_id = auth.uid() limit 1;
  if not found then raise exception 'Cadastro de motorista não encontrado.'; end if;
  select * into v_settings from public.driver_payment_settings where driver_id = v_driver.id;
  select * into v_connect from public.driver_connect_accounts where driver_id = v_driver.id and provider = 'stripe' limit 1;
  select * into v_platform from public.platform_operation_settings where id = 1;

  select coalesce(jsonb_agg(jsonb_build_object(
    'method', option.method,
    'payment_timing', 'postpaid',
    'payment_channel', 'physical',
    'enabled', coalesce(c.enabled, false)
  ) order by option.sort_order), '[]'::jsonb)
  into v_items
  from (values ('pix',1),('card',2),('cash',3)) as option(method,sort_order)
  left join public.driver_payment_capabilities c
    on c.driver_id = v_driver.id
   and c.method = option.method
   and c.payment_timing = 'postpaid'
   and c.payment_channel = 'physical';

  return jsonb_build_object(
    'items', v_items,
    'physical_pix_key', v_settings.physical_pix_key,
    'card_machine_label', v_settings.card_machine_label,
    'payout_pix_enabled', coalesce(v_settings.payout_pix_enabled, false),
    'payout_pix_key', v_settings.payout_pix_key,
    'payout_pix_key_type', v_settings.payout_pix_key_type,
    'asaas_payout_available', coalesce(v_platform.asaas_pix_enabled, false)
      and coalesce(v_platform.asaas_payout_enabled, false),
    'pix_online_provider', v_platform.pix_online_provider,
    'stripe_connect', case when v_connect.id is null then jsonb_build_object(
      'status','not_started','transfers_enabled',false,'payouts_enabled',false
    ) else jsonb_build_object(
      'status',v_connect.onboarding_status,
      'details_submitted',v_connect.details_submitted,
      'transfers_enabled',v_connect.transfers_enabled,
      'payouts_enabled',v_connect.payouts_enabled,
      'disabled_reason',v_connect.disabled_reason
    ) end
  );
end;
$$;

revoke all on function public.get_driver_payment_capabilities_rpc() from public;
grant execute on function public.get_driver_payment_capabilities_rpc() to authenticated;

drop function if exists public.save_driver_payment_capabilities_rpc(jsonb,text,text);
create or replace function public.save_driver_payment_capabilities_rpc(
  p_capabilities jsonb,
  p_physical_pix_key text default null,
  p_card_machine_label text default null,
  p_payout_pix_enabled boolean default false,
  p_payout_pix_key text default null,
  p_payout_pix_key_type text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_item jsonb;
  v_method text;
  v_enabled boolean;
  v_pix_key text := nullif(trim(coalesce(p_physical_pix_key,'')), '');
  v_card_label text := nullif(trim(coalesce(p_card_machine_label,'')), '');
  v_payout_key text := nullif(trim(coalesce(p_payout_pix_key,'')), '');
  v_payout_type text := upper(nullif(trim(coalesce(p_payout_pix_key_type,'')), ''));
  v_pix_enabled boolean := false;
  v_card_enabled boolean := false;
begin
  select * into v_driver from public.drivers where user_id = auth.uid() for update;
  if not found then raise exception 'Cadastro de motorista não encontrado.'; end if;
  if jsonb_typeof(coalesce(p_capabilities,'[]'::jsonb)) <> 'array' then
    raise exception 'Lista de pagamentos inválida.';
  end if;
  if length(coalesce(v_pix_key,'')) > 140 or length(coalesce(v_payout_key,'')) > 140 then
    raise exception 'A chave Pix excede o tamanho permitido.';
  end if;
  if p_payout_pix_enabled and (v_payout_key is null or v_payout_type not in ('CPF','CNPJ','EMAIL','PHONE','EVP')) then
    raise exception 'Informe uma chave Pix de repasse e o tipo correto.';
  end if;
  if p_payout_pix_enabled and v_payout_type = 'CPF'
     and length(regexp_replace(v_payout_key, '[^0-9]', '', 'g')) <> 11 then
    raise exception 'A chave Pix CPF deve conter 11 dígitos.';
  end if;
  if p_payout_pix_enabled and v_payout_type = 'CNPJ'
     and length(regexp_replace(v_payout_key, '[^0-9]', '', 'g')) <> 14 then
    raise exception 'A chave Pix CNPJ deve conter 14 dígitos.';
  end if;
  if p_payout_pix_enabled and v_payout_type = 'EMAIL'
     and v_payout_key !~* '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'Informe uma chave Pix de e-mail válida.';
  end if;
  if p_payout_pix_enabled and v_payout_type = 'PHONE'
     and length(regexp_replace(v_payout_key, '[^0-9]', '', 'g')) not between 10 and 13 then
    raise exception 'Informe o telefone Pix com DDD e código do país quando necessário.';
  end if;
  if p_payout_pix_enabled and v_payout_type = 'EVP'
     and v_payout_key !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
    raise exception 'Informe uma chave Pix aleatória válida.';
  end if;

  update public.driver_payment_capabilities set enabled = false, updated_at = now()
  where driver_id = v_driver.id;

  for v_item in select value from jsonb_array_elements(p_capabilities)
  loop
    v_method := lower(trim(coalesce(v_item ->> 'method','')));
    v_enabled := coalesce((v_item ->> 'enabled')::boolean, false);
    if v_method not in ('pix','card','cash') then raise exception 'Forma de pagamento físico inválida.'; end if;
    insert into public.driver_payment_capabilities(driver_id,method,payment_timing,payment_channel,enabled)
    values (v_driver.id,v_method,'postpaid','physical',v_enabled)
    on conflict (driver_id,method,payment_timing,payment_channel)
    do update set enabled=excluded.enabled, updated_at=now();
    if v_method='pix' and v_enabled then v_pix_enabled:=true; end if;
    if v_method='card' and v_enabled then v_card_enabled:=true; end if;
  end loop;

  if v_pix_enabled and v_pix_key is null then raise exception 'Informe a chave Pix usada no recebimento físico.'; end if;
  if v_card_enabled and v_card_label is null then raise exception 'Informe como identificar sua maquininha.'; end if;

  insert into public.driver_payment_settings(
    driver_id,physical_pix_key,card_machine_label,
    payout_pix_enabled,payout_pix_key,payout_pix_key_type,payout_pix_updated_at
  ) values (
    v_driver.id,v_pix_key,v_card_label,
    coalesce(p_payout_pix_enabled,false),v_payout_key,v_payout_type,
    case when p_payout_pix_enabled then now() else null end
  )
  on conflict (driver_id) do update set
    physical_pix_key=excluded.physical_pix_key,
    card_machine_label=excluded.card_machine_label,
    payout_pix_enabled=excluded.payout_pix_enabled,
    payout_pix_key=excluded.payout_pix_key,
    payout_pix_key_type=excluded.payout_pix_key_type,
    payout_pix_updated_at=case
      when public.driver_payment_settings.payout_pix_key is distinct from excluded.payout_pix_key
        or public.driver_payment_settings.payout_pix_key_type is distinct from excluded.payout_pix_key_type
      then excluded.payout_pix_updated_at
      else public.driver_payment_settings.payout_pix_updated_at
    end,
    updated_at=now();

  return public.get_driver_payment_capabilities_rpc();
end;
$$;

revoke all on function public.save_driver_payment_capabilities_rpc(jsonb,text,text,boolean,text,text) from public;
grant execute on function public.save_driver_payment_capabilities_rpc(jsonb,text,text,boolean,text,text) to authenticated;



-- ---------------------------------------------------------------------------
-- A recuperação digital considera Stripe Connect OU chave Pix Asaas pronta.
-- ---------------------------------------------------------------------------
create or replace function public.driver_has_digital_payout_internal(p_driver_id uuid)
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select exists (
    select 1 from public.driver_connect_accounts a
    where a.driver_id = p_driver_id
      and a.provider = 'stripe'
      and a.details_submitted
      and a.transfers_enabled
      and a.onboarding_status = 'enabled'
  ) or exists (
    select 1
    from public.driver_payment_settings dps
    join public.platform_operation_settings pos on pos.id = 1
    where dps.driver_id = p_driver_id
      and pos.asaas_pix_enabled
      and pos.asaas_payout_enabled
      and dps.payout_pix_enabled
      and nullif(trim(coalesce(dps.payout_pix_key,'')), '') is not null
      and dps.payout_pix_key_type in ('CPF','CNPJ','EMAIL','PHONE','EVP')
  );
$$;

revoke all on function public.driver_has_digital_payout_internal(uuid) from public, anon, authenticated;
grant execute on function public.driver_has_digital_payout_internal(uuid) to service_role;

create or replace function public.refresh_driver_wallet_state_internal(p_driver_id uuid)
returns public.driver_wallets
language plpgsql
security definer
set search_path = public
as $$
declare
  v_wallet public.driver_wallets;
  v_settings public.platform_operation_settings;
  v_status text;
  v_recovery boolean;
  v_digital_ready boolean;
begin
  perform public.ensure_driver_wallet_internal(p_driver_id);
  select * into v_wallet from public.driver_wallets where driver_id=p_driver_id for update;
  select * into v_settings from public.platform_operation_settings where id=1;
  v_digital_ready := public.driver_has_digital_payout_internal(p_driver_id);

  if coalesce(v_settings.driver_wallet_enabled,false) is false then
    v_status:='normal'; v_recovery:=false;
  elsif v_wallet.balance >= 0 then
    v_status:='normal'; v_recovery:=false;
  elsif v_wallet.recovery_mode_enabled and v_digital_ready then
    v_status:='recovery_only'; v_recovery:=true;
  elsif abs(v_wallet.balance) >= v_settings.driver_wallet_negative_limit
    and coalesce(v_settings.driver_wallet_auto_recovery,true) and v_digital_ready then
    v_status:='recovery_only'; v_recovery:=true;
  elsif abs(v_wallet.balance) >= v_settings.driver_wallet_negative_limit then
    v_status:='blocked'; v_recovery:=false;
  elsif abs(v_wallet.balance) >= v_settings.driver_wallet_warning_limit then
    v_status:='warning'; v_recovery:=false;
  else
    v_status:='normal'; v_recovery:=false;
  end if;

  if v_wallet.status is distinct from v_status
     or v_wallet.recovery_mode_enabled is distinct from v_recovery
     or (v_status='blocked' and v_wallet.blocked_at is null)
     or (v_status<>'blocked' and v_wallet.blocked_at is not null) then
    update public.driver_wallets set
      status=v_status,
      recovery_mode_enabled=v_recovery,
      blocked_at=case when v_status='blocked' then coalesce(blocked_at,now()) else null end,
      state_version=state_version+1,
      updated_at=now()
    where id=v_wallet.id returning * into v_wallet;
  end if;

  if v_status='blocked' then
    update public.drivers set is_online=false, updated_at=now()
    where id=p_driver_id and is_online is true;
    update public.ride_offers set status='expired', responded_at=coalesce(responded_at,now())
    where driver_id=p_driver_id and status='pending';
  elsif v_status='recovery_only' then
    update public.ride_offers ro set status='expired', responded_at=coalesce(ro.responded_at,now())
    from public.ride_requests rr
    where ro.driver_id=p_driver_id and ro.ride_request_id=rr.id and ro.status='pending'
      and not (rr.payment_channel='online' and rr.payment_timing='prepaid' and rr.payment_method in ('pix','card'));
  end if;
  return v_wallet;
end;
$$;

revoke all on function public.refresh_driver_wallet_state_internal(uuid) from public,anon,authenticated;
grant execute on function public.refresh_driver_wallet_state_internal(uuid) to service_role;

create or replace function public.refresh_driver_wallet_after_payout_settings()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.refresh_driver_wallet_state_internal(new.driver_id);
  return new;
end;
$$;

drop trigger if exists trg_refresh_wallet_after_payout_settings on public.driver_payment_settings;
create trigger trg_refresh_wallet_after_payout_settings
after insert or update of payout_pix_enabled,payout_pix_key,payout_pix_key_type
on public.driver_payment_settings
for each row execute function public.refresh_driver_wallet_after_payout_settings();

alter table public.driver_transfers
  add column if not exists pending_refund_reconciliation_amount numeric(12,2) not null default 0,
  add column if not exists pending_refund_reference text;

alter table public.driver_transfers
  drop constraint if exists driver_transfers_wallet_amounts_check;
alter table public.driver_transfers
  add constraint driver_transfers_wallet_amounts_check check (
    gross_amount >= 0
    and debt_recovered_amount >= 0
    and debt_recovery_reversed_amount >= 0
    and pending_refund_reconciliation_amount >= 0
    and debt_recovered_amount <= gross_amount + 0.01
    and debt_recovery_reversed_amount <= debt_recovered_amount + 0.01
  );

-- ---------------------------------------------------------------------------
-- Recuperação após estorno de Pix já repassado externamente.
-- Transferência Pix concluída não é presumida reversível: a parcela do
-- motorista volta como dívida, compensada nos próximos recebimentos.
-- ---------------------------------------------------------------------------
create or replace function public.reconcile_external_driver_payout_refund_rpc(
  p_driver_transfer_id uuid,
  p_amount numeric,
  p_source_key text,
  p_provider_refund_id text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_transfer public.driver_transfers;
  v_amount numeric(12,2);
  v_result jsonb;
begin
  if auth.role() <> 'service_role' then raise exception 'Apenas o backend financeiro.'; end if;
  select * into v_transfer from public.driver_transfers where id=p_driver_transfer_id for update;
  if not found then raise exception 'Repasse não encontrado.'; end if;
  v_amount := round(least(greatest(coalesce(p_amount,0),0), greatest(v_transfer.amount-v_transfer.reversed_amount,0)),2);
  if v_amount < 0.01 then return jsonb_build_object('duplicate',true,'amount',0); end if;

  v_result := public.post_driver_wallet_entry_internal(
    v_transfer.driver_id,
    -v_amount,
    'admin_adjustment',
    p_source_key,
    'Recomposição após estorno de corrida já repassada via Pix',
    v_transfer.ride_id,
    v_transfer.id,
    jsonb_build_object('provider',v_transfer.provider,'provider_refund_id',p_provider_refund_id),
    null
  );

  update public.driver_transfers set
    reversed_amount=least(amount,reversed_amount+v_amount),
    status=case when reversed_amount+v_amount >= amount-0.009 then 'reversed' else 'partially_reversed' end,
    reversed_at=now(), updated_at=now()
  where id=v_transfer.id;

  return v_result || jsonb_build_object('amount',v_amount);
end;
$$;

revoke all on function public.reconcile_external_driver_payout_refund_rpc(uuid,numeric,text,text) from public,anon,authenticated;
grant execute on function public.reconcile_external_driver_payout_refund_rpc(uuid,numeric,text,text) to service_role;

-- ---------------------------------------------------------------------------
-- Resumo da carteira atualizado com o provedor efetivo.
-- ---------------------------------------------------------------------------
create or replace function public.get_my_driver_wallet_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_wallet public.driver_wallets;
  v_settings public.platform_operation_settings;
  v_payment_settings public.driver_payment_settings;
  v_entries jsonb;
  v_topups jsonb;
  v_connect public.driver_connect_accounts;
  v_asaas_ready boolean;
begin
  select * into v_driver from public.drivers where user_id=auth.uid() limit 1;
  if not found then raise exception 'Motorista não encontrado.'; end if;
  perform public.ensure_driver_wallet_internal(v_driver.id);
  v_wallet := public.refresh_driver_wallet_state_internal(v_driver.id);
  select * into v_settings from public.platform_operation_settings where id=1;
  select * into v_payment_settings from public.driver_payment_settings where driver_id=v_driver.id;
  select * into v_connect from public.driver_connect_accounts where driver_id=v_driver.id and provider='stripe' limit 1;
  v_asaas_ready := coalesce(v_settings.asaas_pix_enabled,false)
    and coalesce(v_settings.asaas_payout_enabled,false)
    and coalesce(v_payment_settings.payout_pix_enabled,false)
    and nullif(trim(coalesce(v_payment_settings.payout_pix_key,'')),'') is not null;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',e.id,'ride_id',e.ride_id,'entry_type',e.entry_type,'amount',e.amount,
    'balance_after',e.balance_after,'description',e.description,'metadata',e.metadata,'created_at',e.created_at
  ) order by e.created_at desc),'[]'::jsonb) into v_entries
  from (select * from public.driver_wallet_entries where driver_id=v_driver.id order by created_at desc limit 50) e;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',t.id,'method',t.method,'provider',t.provider,'amount',t.amount,'status',t.status,
    'checkout_url',t.checkout_url,'pix_qr_code',t.pix_qr_code,'pix_qr_code_image',t.pix_qr_code_image,
    'boleto_number',t.boleto_number,'boleto_pdf_url',t.boleto_pdf_url,'boleto_hosted_url',t.boleto_hosted_url,
    'provider_receipt_url',t.provider_receipt_url,'expires_at',t.expires_at,'paid_at',t.paid_at,'created_at',t.created_at
  ) order by t.created_at desc),'[]'::jsonb) into v_topups
  from (select * from public.driver_wallet_topups where driver_id=v_driver.id order by created_at desc limit 20) t;

  return jsonb_build_object(
    'enabled',coalesce(v_settings.driver_wallet_enabled,false),
    'wallet',to_jsonb(v_wallet),'balance',v_wallet.balance,
    'debt_balance',greatest(0,-v_wallet.balance),'credit_balance',greatest(0,v_wallet.balance),
    'status',v_wallet.status,'recovery_mode_enabled',v_wallet.recovery_mode_enabled,
    'can_go_online',v_wallet.status<>'blocked',
    'digital_recovery_available',v_asaas_ready or (
      coalesce(v_connect.transfers_enabled,false) and coalesce(v_connect.onboarding_status,'')='enabled'
    ),
    'limits',jsonb_build_object('warning',v_settings.driver_wallet_warning_limit,'blocked',v_settings.driver_wallet_negative_limit,'topup_min',v_settings.driver_wallet_topup_min_amount),
    'methods',jsonb_build_object('pix',v_settings.driver_wallet_pix_enabled,'boleto',v_settings.driver_wallet_boleto_enabled),
    'providers',jsonb_build_object(
      'pix',v_settings.driver_wallet_pix_provider,
      'asaas_payout_ready',v_asaas_ready,
      'stripe_connect_ready',coalesce(v_connect.transfers_enabled,false) and coalesce(v_connect.onboarding_status,'')='enabled'
    ),
    'entries',v_entries,'topups',v_topups
  );
end;
$$;

revoke all on function public.get_my_driver_wallet_rpc() from public;
grant execute on function public.get_my_driver_wallet_rpc() to authenticated;

-- Realtime para alterações da chave/configuração não é necessário; o app lê via RPC.
