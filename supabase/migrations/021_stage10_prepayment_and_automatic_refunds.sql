-- Rider X - Etapa 10.1
-- Pre-pagamento antes do matching e estorno automatico em cancelamentos.

create extension if not exists pgcrypto;
create extension if not exists postgis;

alter table public.ride_requests
  add column if not exists payment_status text not null default 'pending',
  add column if not exists payment_provider text,
  add column if not exists payment_reference text,
  add column if not exists payment_error text,
  add column if not exists paid_at timestamptz,
  add column if not exists refunded_at timestamptz,
  add column if not exists payment_refunded_amount numeric(12,2) not null default 0,
  add column if not exists payment_retained_amount numeric(12,2) not null default 0;

alter table public.ride_requests drop constraint if exists ride_requests_status_check;
alter table public.ride_requests
  add constraint ride_requests_status_check
  check (status in (
    'awaiting_payment', 'searching', 'accepted', 'driver_arriving',
    'driver_arrived', 'in_progress', 'completed', 'cancelled', 'expired'
  ));

drop index if exists public.uq_active_ride_request_per_client;
create unique index uq_active_ride_request_per_client
  on public.ride_requests(client_id)
  where status in (
    'awaiting_payment', 'searching', 'accepted', 'driver_arriving',
    'driver_arrived', 'in_progress'
  );

alter table public.payment_transactions
  alter column ride_id drop not null,
  add column if not exists ride_request_id uuid references public.ride_requests(id) on delete cascade,
  add column if not exists refunded_amount numeric(12,2) not null default 0,
  add column if not exists retained_amount numeric(12,2) not null default 0;

alter table public.payment_transactions
  drop constraint if exists payment_transactions_status_check;
alter table public.payment_transactions
  add constraint payment_transactions_status_check
  check (status in (
    'pending', 'in_process', 'approved', 'refund_pending',
    'partially_refunded', 'rejected', 'cancelled', 'refunded',
    'charged_back', 'expired', 'failed'
  ));

alter table public.payment_transactions
  drop constraint if exists payment_transactions_target_check;
alter table public.payment_transactions
  add constraint payment_transactions_target_check
  check (ride_id is not null or ride_request_id is not null);

create index if not exists idx_payment_transactions_request_created
  on public.payment_transactions(ride_request_id, created_at desc);

update public.payment_transactions pt
   set ride_request_id = r.ride_request_id,
       updated_at = now()
  from public.rides r
 where pt.ride_id = r.id
   and pt.ride_request_id is null;

update public.ride_requests rr
   set payment_status = r.payment_status,
       payment_provider = r.payment_provider,
       payment_reference = r.payment_reference,
       paid_at = r.paid_at,
       refunded_at = r.refunded_at,
       updated_at = now()
  from public.rides r
 where r.ride_request_id = rr.id
   and r.payment_status is not null;

drop policy if exists payment_transactions_participants_select on public.payment_transactions;
create policy payment_transactions_participants_select
on public.payment_transactions for select
to authenticated
using (
  user_id = auth.uid()
  or public.is_admin()
  or exists (
    select 1
    from public.rides r
    join public.drivers d on d.id = r.driver_id
    where r.id = payment_transactions.ride_id
      and d.user_id = auth.uid()
  )
);

-- Os motivos existentes tambem podem cancelar uma intencao ainda nao paga.
update public.ride_cancellation_reasons
set allowed_statuses = array_append(allowed_statuses, 'awaiting_payment')
where not ('awaiting_payment' = any(allowed_statuses));

-- Cria a solicitacao, mas so inicia matching depois do pagamento online.
drop function if exists public.request_ride_rpc(
  text, double precision, double precision, text, double precision,
  double precision, text, text, text, numeric, integer
);
create or replace function public.request_ride_rpc(
  p_pickup_address text,
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_address text,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_payment_method text default 'cash',
  p_city text default null,
  p_vehicle_category text default 'x_compact',
  p_estimated_distance_km numeric default null,
  p_estimated_duration_min integer default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user uuid := auth.uid();
  v_profile public.profiles;
  v_service jsonb;
  v_config jsonb;
  v_region_id uuid;
  v_category text := public.normalize_vehicle_category(p_vehicle_category);
  v_estimate jsonb;
  v_quote jsonb;
  v_distance numeric(10,2);
  v_duration integer;
  v_started timestamptz := now();
  v_online_payment boolean := lower(coalesce(p_payment_method, 'cash')) in ('pix', 'card');
  v_request public.ride_requests;
  v_offers integer := 0;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  select * into v_profile from public.profiles where id = v_user;
  if not found or v_profile.status <> 'active' then
    raise exception 'Perfil invalido ou bloqueado.';
  end if;
  if exists (
    select 1 from public.ride_requests
    where client_id = v_user
      and status in (
        'awaiting_payment', 'searching', 'accepted', 'driver_arriving',
        'driver_arrived', 'in_progress'
      )
  ) then
    raise exception 'Voce ja possui uma corrida ou pagamento em andamento.';
  end if;

  v_service := public.check_route_serviceability(
    p_pickup_lat, p_pickup_lng, p_destination_lat, p_destination_lng, p_city
  );
  if coalesce((v_service ->> 'serviceable')::boolean, false) is not true then
    raise exception '%', v_service ->> 'message';
  end if;
  if not (v_service -> 'category_codes' ? v_category) then
    raise exception 'A categoria selecionada nao atende esta rota.';
  end if;

  v_region_id := (v_service -> 'pickup_region' ->> 'id')::uuid;
  v_config := v_service -> 'operation_config';
  v_estimate := public.calculate_ride_estimate(
    p_pickup_lat, p_pickup_lng, p_destination_lat, p_destination_lng, p_city
  );
  v_distance := greatest(
    .10,
    (v_estimate ->> 'distance_km')::numeric,
    coalesce(p_estimated_distance_km, (v_estimate ->> 'distance_km')::numeric)
  );
  v_duration := greatest(
    1,
    ceil((v_distance / 90.0) * 60.0)::integer,
    coalesce(p_estimated_duration_min, (v_estimate ->> 'duration_min')::integer)
  );
  v_quote := public.calculate_category_fare(
    v_category, v_distance, v_duration, p_pickup_lat, p_pickup_lng, p_city
  );

  insert into public.ride_requests(
    client_id, pickup_address, pickup_lat, pickup_lng, pickup_location,
    destination_address, destination_lat, destination_lng, destination_location,
    estimated_distance_km, estimated_duration_min, estimated_price,
    payment_method, payment_status, payment_provider,
    vehicle_category, fare_snapshot, service_region_id, operation_snapshot,
    search_started_at, search_expires_at, search_radius_km, status
  ) values (
    v_user, p_pickup_address, p_pickup_lat, p_pickup_lng,
    st_setsrid(st_makepoint(p_pickup_lng, p_pickup_lat), 4326)::geography,
    p_destination_address, p_destination_lat, p_destination_lng,
    st_setsrid(st_makepoint(p_destination_lng, p_destination_lat), 4326)::geography,
    v_distance, v_duration, (v_quote ->> 'estimated_price')::numeric,
    coalesce(nullif(lower(p_payment_method), ''), 'cash'),
    case when v_online_payment then 'pending' else 'pending_cash' end,
    case when v_online_payment then 'mercado_pago' else 'cash' end,
    v_category, v_quote, v_region_id, v_config,
    case when v_online_payment then null else v_started end,
    case when v_online_payment then null else
      v_started + make_interval(mins => (v_config ->> 'search_timeout_minutes')::integer)
    end,
    (v_config ->> 'search_radius_km')::numeric,
    case when v_online_payment then 'awaiting_payment' else 'searching' end
  ) returning * into v_request;

  if not v_online_payment then
    v_offers := public.create_nearby_driver_offers(v_request.id, 12);
  end if;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'estimate', v_quote,
    'serviceability', v_service,
    'operation_config', v_config,
    'offers_count', coalesce(v_offers, 0),
    'requires_payment', v_online_payment
  );
end;
$$;

grant execute on function public.request_ride_rpc(
  text, double precision, double precision, text, double precision,
  double precision, text, text, text, numeric, integer
) to authenticated;

-- Chamado exclusivamente pelo webhook depois que a transacao foi aprovada.
create or replace function public.activate_paid_ride_request_rpc(
  p_ride_request_id uuid,
  p_transaction_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.ride_requests;
  v_transaction public.payment_transactions;
  v_started timestamptz := now();
  v_timeout integer;
  v_offers integer := 0;
  v_activated boolean := false;
begin
  select * into v_transaction
  from public.payment_transactions
  where id = p_transaction_id
    and ride_request_id = p_ride_request_id
  for update;
  if not found or v_transaction.status <> 'approved' then
    raise exception 'O pagamento ainda nao foi aprovado.';
  end if;

  select * into v_request
  from public.ride_requests
  where id = p_ride_request_id
  for update;
  if not found then raise exception 'Solicitacao nao encontrada.'; end if;

  update public.ride_requests
     set payment_status = 'paid',
         payment_provider = v_transaction.provider,
         payment_reference = v_transaction.provider_payment_id,
         paid_at = coalesce(v_transaction.paid_at, now()),
         payment_error = null,
         updated_at = now()
   where id = v_request.id
   returning * into v_request;

  if v_request.status = 'awaiting_payment' then
    v_activated := true;
    v_timeout := greatest(
      1,
      coalesce((v_request.operation_snapshot ->> 'search_timeout_minutes')::integer, 5)
    );
    update public.ride_requests
       set status = 'searching',
           search_started_at = v_started,
           search_expires_at = v_started + make_interval(mins => v_timeout),
           updated_at = now(),
           state_version = state_version + 1
     where id = v_request.id
     returning * into v_request;
    v_offers := public.create_nearby_driver_offers(v_request.id, 12);
  end if;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'offers_count', coalesce(v_offers, 0),
    'activated', v_activated
  );
end;
$$;

revoke all on function public.activate_paid_ride_request_rpc(uuid, uuid) from public;
revoke all on function public.activate_paid_ride_request_rpc(uuid, uuid) from authenticated;
grant execute on function public.activate_paid_ride_request_rpc(uuid, uuid) to service_role;

-- A corrida aceita herda a cobranca aprovada, e a transacao passa a apontar
-- tambem para a corrida criada.
create or replace function public.apply_prepaid_payment_to_ride()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.ride_requests;
  v_transaction public.payment_transactions;
begin
  select * into v_request
  from public.ride_requests
  where id = new.ride_request_id;

  if v_request.payment_status = 'paid' then
    select * into v_transaction
    from public.payment_transactions
    where ride_request_id = v_request.id
      and status in ('approved', 'partially_refunded')
    order by created_at desc
    limit 1;

    new.payment_status := 'paid';
    new.payment_method := v_request.payment_method;
    new.payment_provider := coalesce(v_request.payment_provider, v_transaction.provider);
    new.payment_reference := coalesce(v_request.payment_reference, v_transaction.provider_payment_id);
    new.paid_at := coalesce(v_request.paid_at, v_transaction.paid_at, now());
  end if;
  return new;
end;
$$;

drop trigger if exists trg_apply_prepaid_payment_to_ride on public.rides;
create trigger trg_apply_prepaid_payment_to_ride
before insert on public.rides
for each row execute function public.apply_prepaid_payment_to_ride();

create or replace function public.link_prepaid_transaction_to_ride()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.payment_transactions
     set ride_id = new.id,
         updated_at = now()
   where ride_request_id = new.ride_request_id
     and ride_id is null;
  return new;
end;
$$;

drop trigger if exists trg_link_prepaid_transaction_to_ride on public.rides;
create trigger trg_link_prepaid_transaction_to_ride
after insert on public.rides
for each row execute function public.link_prepaid_transaction_to_ride();

-- O valor pre-pago e o preco travado. A finalizacao operacional nao pode
-- voltar o pagamento para pendente nem recalcular uma cobranca ja capturada.
create or replace function public.preserve_prepaid_payment_on_finish()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_transaction public.payment_transactions;
  v_fee_percent numeric(5,2);
begin
  if new.status = 'completed' then
    select * into v_transaction
    from public.payment_transactions
    where (ride_id = new.id or ride_request_id = new.ride_request_id)
      and status = 'approved'
    order by created_at desc
    limit 1;

    if found then
      v_fee_percent := greatest(
        0,
        coalesce(nullif(new.fare_snapshot ->> 'platform_fee_percent', '')::numeric, 15)
      );
      new.final_price := v_transaction.amount;
      new.platform_fee := round((v_transaction.amount * v_fee_percent / 100)::numeric, 2);
      new.driver_earning := greatest(0, v_transaction.amount - new.platform_fee);
      new.payment_status := 'paid';
      new.payment_provider := v_transaction.provider;
      new.payment_reference := v_transaction.provider_payment_id;
      new.paid_at := coalesce(v_transaction.paid_at, new.paid_at, now());
      new.refunded_at := null;
      new.payment_error := null;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_preserve_prepaid_payment_on_finish on public.rides;
create trigger trg_preserve_prepaid_payment_on_finish
before update of status, payment_status on public.rides
for each row execute function public.preserve_prepaid_payment_on_finish();

create or replace function public.get_request_payment_rpc(p_ride_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_request public.ride_requests;
  v_ride public.rides;
  v_transaction public.payment_transactions;
begin
  select * into v_request
  from public.ride_requests
  where id = p_ride_request_id;
  if not found then raise exception 'Solicitacao nao encontrada.'; end if;
  if not (public.is_admin() or v_request.client_id = v_user) then
    raise exception 'Sem permissao para consultar este pagamento.';
  end if;

  select * into v_ride
  from public.rides
  where ride_request_id = v_request.id
  limit 1;
  select * into v_transaction
  from public.payment_transactions
  where ride_request_id = v_request.id
  order by created_at desc
  limit 1;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) end,
    'transaction', case when v_transaction.id is null then null else to_jsonb(v_transaction) end
  );
end;
$$;

grant execute on function public.get_request_payment_rpc(uuid) to authenticated;

-- Restaura tanto corridas ativas quanto a etapa aguardando pagamento.
create or replace function public.get_my_active_ride_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_request public.ride_requests;
  v_ride public.rides;
  v_driver public.drivers;
  v_driver_profile public.profiles;
  v_vehicle public.vehicles;
  v_offers integer := 0;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;

  select * into v_request
  from public.ride_requests
  where client_id = v_user
    and status in (
      'awaiting_payment', 'searching', 'accepted', 'driver_arriving',
      'driver_arrived', 'in_progress'
    )
  order by created_at desc
  limit 1;

  if not found then
    select * into v_ride
    from public.rides
    where client_id = v_user
      and status = 'completed'
      and coalesce(payment_status, 'pending') not in (
        'paid', 'refunded', 'partially_refunded', 'charged_back'
      )
    order by finished_at desc nulls last, created_at desc
    limit 1;
    if found then
      select * into v_request
      from public.ride_requests
      where id = v_ride.ride_request_id;
    else
      return jsonb_build_object(
        'ride_request', null, 'ride', null, 'driver', null,
        'driver_profile', null, 'vehicle', null, 'offers_count', 0
      );
    end if;
  else
    select * into v_ride
    from public.rides
    where ride_request_id = v_request.id
    limit 1;
  end if;

  if v_ride.driver_id is not null then
    select * into v_driver from public.drivers where id = v_ride.driver_id;
    select * into v_driver_profile from public.profiles where id = v_driver.user_id;
  end if;
  if v_ride.vehicle_id is not null then
    select * into v_vehicle from public.vehicles where id = v_ride.vehicle_id;
  end if;
  select count(*)::integer into v_offers
  from public.ride_offers
  where ride_request_id = v_request.id;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) end,
    'driver', case when v_driver.id is null then null else to_jsonb(v_driver) end,
    'driver_profile', case when v_driver_profile.id is null then null else to_jsonb(v_driver_profile) end,
    'vehicle', case when v_vehicle.id is null then null else to_jsonb(v_vehicle) end,
    'boarding_code', case when v_ride.id is null then null else v_ride.boarding_code end,
    'offers_count', coalesce(v_offers, 0),
    'payment_required', v_request.status = 'awaiting_payment'
  ) || case
    when v_request.status = 'searching'
      then coalesce(public.dynamic_ride_search_meta(v_request.id), '{}'::jsonb)
    else '{}'::jsonb
  end;
end;
$$;

grant execute on function public.get_my_active_ride_rpc() to authenticated;

-- A taxa passa a valer assim que um motorista aceita. Antes do aceite,
-- inclusive em timeout, o valor retido e zero.
create or replace function public.get_cancel_options_rpc(
  p_ride_request_id uuid default null,
  p_ride_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_driver_id uuid;
  v_role text;
  v_request public.ride_requests;
  v_ride public.rides;
  v_status text;
  v_config jsonb;
  v_fee numeric(12,2) := 0;
  v_items jsonb;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  select id into v_driver_id from public.drivers where user_id = v_user limit 1;
  if p_ride_id is not null then
    select * into v_ride from public.rides where id = p_ride_id;
    if not found then raise exception 'Corrida nao encontrada.'; end if;
    p_ride_request_id := v_ride.ride_request_id;
  end if;
  select * into v_request from public.ride_requests where id = p_ride_request_id;
  if not found then raise exception 'Solicitacao nao encontrada.'; end if;
  if v_ride.id is null then
    select * into v_ride from public.rides where ride_request_id = v_request.id limit 1;
  end if;

  if public.is_admin() then v_role := 'admin';
  elsif v_request.client_id = v_user then v_role := 'client';
  elsif v_driver_id is not null and
        (v_request.selected_driver_id = v_driver_id or v_ride.driver_id = v_driver_id)
    then v_role := 'driver';
  else raise exception 'Sem permissao para esta corrida.';
  end if;

  v_status := coalesce(v_ride.status, v_request.status);
  v_config := case
    when v_request.operation_snapshot <> '{}'::jsonb then v_request.operation_snapshot
    else public.operation_config_for_region(v_request.service_region_id)
  end;

  if v_role = 'client' and v_status in ('accepted', 'driver_arriving') then
    v_fee := coalesce((v_config ->> 'cancellation_fee')::numeric, 0);
  elsif v_role = 'client' and v_status = 'driver_arrived' then
    v_fee := coalesce((v_config ->> 'cancellation_arrived_fee')::numeric, 0);
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'code', r.code,
    'title', r.title,
    'description', r.description,
    'safety_related', r.safety_related,
    'requires_detail', r.requires_detail,
    'sort_order', r.sort_order
  ) order by r.sort_order, r.title), '[]'::jsonb)
  into v_items
  from public.ride_cancellation_reasons r
  where r.active
    and (r.actor_role = 'both' or r.actor_role = v_role)
    and v_status = any(r.allowed_statuses);

  return jsonb_build_object(
    'actor_role', v_role,
    'status', v_status,
    'estimated_fee', v_fee,
    'estimated_refund', greatest(0, coalesce(v_request.estimated_price, 0) - v_fee),
    'paid_amount', coalesce(v_request.estimated_price, 0),
    'payment_method', v_request.payment_method,
    'payment_status', v_request.payment_status,
    'currency', 'BRL',
    'items', v_items,
    'operation_config', v_config
  );
end;
$$;

create or replace function public.cancel_ride_secure_rpc(
  p_ride_request_id uuid default null,
  p_ride_id uuid default null,
  p_reason_code text default null,
  p_reason_text text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_driver public.drivers;
  v_admin boolean := public.is_admin();
  v_role text;
  v_request public.ride_requests;
  v_ride public.rides;
  v_reason public.ride_cancellation_reasons;
  v_status text;
  v_config jsonb;
  v_fee numeric(12,2) := 0;
  v_fee_status text := 'not_applicable';
  v_cancellation public.ride_cancellations;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  select * into v_driver from public.drivers where user_id = v_user limit 1;

  if p_ride_id is not null then
    select * into v_ride from public.rides where id = p_ride_id for update;
    if not found then raise exception 'Corrida nao encontrada.'; end if;
    p_ride_request_id := v_ride.ride_request_id;
  end if;
  select * into v_request
  from public.ride_requests
  where id = p_ride_request_id
  for update;
  if not found then raise exception 'Solicitacao nao encontrada.'; end if;
  if v_ride.id is null then
    select * into v_ride
    from public.rides
    where ride_request_id = v_request.id
    for update;
  end if;

  if v_admin then v_role := 'admin';
  elsif v_request.client_id = v_user then v_role := 'client';
  elsif v_driver.id is not null and
        (v_request.selected_driver_id = v_driver.id or v_ride.driver_id = v_driver.id)
    then v_role := 'driver';
  else raise exception 'Sem permissao para cancelar esta corrida.';
  end if;

  v_status := coalesce(v_ride.status, v_request.status);
  if v_status in ('completed', 'cancelled', 'expired') then
    raise exception 'Esta corrida ja foi encerrada.';
  end if;

  if v_role <> 'admin' then
    select * into v_reason
    from public.ride_cancellation_reasons
    where code = p_reason_code
      and active
      and (actor_role = 'both' or actor_role = v_role)
      and v_status = any(allowed_statuses);
    if not found then
      raise exception 'Selecione um motivo valido para o estado atual da corrida.';
    end if;
    if v_reason.requires_detail
       and nullif(trim(coalesce(p_reason_text, '')), '') is null then
      raise exception 'Descreva o motivo do cancelamento.';
    end if;
    if v_status = 'in_progress' and v_reason.safety_related is not true then
      raise exception 'Uma corrida em andamento so pode ser interrompida por seguranca ou emergencia.';
    end if;
  elsif nullif(trim(coalesce(p_reason_text, '')), '') is null then
    p_reason_text := 'Cancelada pelo administrador.';
  end if;

  v_config := case
    when v_request.operation_snapshot <> '{}'::jsonb then v_request.operation_snapshot
    else public.operation_config_for_region(v_request.service_region_id)
  end;
  if v_role = 'client' and v_status in ('accepted', 'driver_arriving') then
    v_fee := coalesce((v_config ->> 'cancellation_fee')::numeric, 0);
  elsif v_role = 'client' and v_status = 'driver_arrived' then
    v_fee := coalesce((v_config ->> 'cancellation_arrived_fee')::numeric, 0);
  end if;
  v_fee := least(greatest(0, v_fee), coalesce(v_request.estimated_price, v_fee));
  if v_fee > 0 then v_fee_status := 'pending'; end if;

  update public.ride_requests
     set status = 'cancelled',
         cancelled_at = now(),
         cancel_reason = coalesce(nullif(trim(p_reason_text), ''), v_reason.title, 'Cancelada'),
         cancelled_by_user_id = v_user,
         cancellation_actor_role = v_role,
         cancellation_reason_code = p_reason_code,
         cancellation_fee = v_fee,
         cancellation_fee_status = v_fee_status,
         state_version = state_version + 1,
         updated_at = now()
   where id = v_request.id
   returning * into v_request;

  update public.ride_offers
     set status = 'expired',
         responded_at = coalesce(responded_at, now())
   where ride_request_id = v_request.id
     and status = 'pending';

  if v_ride.id is not null then
    update public.rides
       set status = 'cancelled',
           cancel_reason = coalesce(nullif(trim(p_reason_text), ''), v_reason.title, 'Cancelada'),
           cancelled_by_user_id = v_user,
           cancellation_actor_role = v_role,
           cancellation_reason_code = p_reason_code,
           cancellation_fee = v_fee,
           cancellation_fee_status = v_fee_status,
           safety_status = case
             when coalesce(v_reason.safety_related, false) then 'incident_reported'
             else safety_status
           end,
           emergency_active = case
             when coalesce(v_reason.safety_related, false) then true
             else emergency_active
           end,
           last_status_at = now(),
           state_version = state_version + 1,
           updated_at = now()
     where id = v_ride.id
     returning * into v_ride;
  end if;

  insert into public.ride_cancellations(
    ride_id, ride_request_id, actor_user_id, actor_role, status_at_cancel,
    reason_code, reason_text, fee_amount, fee_status
  ) values (
    v_ride.id, v_request.id, v_user, v_role, v_status,
    p_reason_code, nullif(trim(p_reason_text), ''), v_fee, v_fee_status
  ) returning * into v_cancellation;

  if v_ride.id is not null then
    insert into public.ride_status_events(
      ride_id, ride_request_id, actor_user_id, actor_role,
      previous_status, new_status, metadata
    ) values (
      v_ride.id, v_request.id, v_user, v_role, v_status, 'cancellation_details',
      jsonb_build_object(
        'reason_code', p_reason_code,
        'reason_text', p_reason_text,
        'fee_amount', v_fee,
        'fee_status', v_fee_status,
        'service_region_id', v_request.service_region_id
      )
    );
  end if;

  if v_role = 'driver' and v_driver.id is not null then
    update public.drivers set is_online = false, updated_at = now()
    where id = v_driver.id;
  elsif v_role in ('client', 'admin')
        and v_ride.driver_id is not null
        and v_status <> 'in_progress' then
    update public.drivers set is_online = true, updated_at = now()
    where id = v_ride.driver_id;
  end if;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) end,
    'cancellation', to_jsonb(v_cancellation),
    'operation_config', v_config,
    'refund_amount', greatest(0, coalesce(v_request.estimated_price, 0) - v_fee)
  );
end;
$$;

grant execute on function public.get_cancel_options_rpc(uuid, uuid) to authenticated;
grant execute on function public.cancel_ride_secure_rpc(uuid, uuid, text, text) to authenticated;

-- Realtime do pre-pagamento.
do $$
begin
  begin
    alter publication supabase_realtime add table public.payment_transactions;
  exception when duplicate_object then null; when undefined_object then null;
  end;
end
$$;
