-- Rider X - Etapa 10.3
-- Recuperacao idempotente de pagamentos de corridas criadas em versoes anteriores.

alter table public.rides
  add column if not exists client_payment_dismissed_at timestamptz;

create or replace function public.dismiss_completed_payment_rpc(p_ride_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_ride public.rides;
begin
  if v_user is null then
    raise exception 'Usuario nao autenticado.';
  end if;

  select * into v_ride
  from public.rides
  where id = p_ride_id
  for update;

  if not found or v_ride.client_id <> v_user then
    raise exception 'Corrida nao encontrada para este cliente.';
  end if;
  if v_ride.status <> 'completed' then
    raise exception 'Somente uma corrida finalizada pode ser removida desta tela.';
  end if;

  update public.rides
     set client_payment_dismissed_at = now(),
         updated_at = now()
   where id = v_ride.id
   returning * into v_ride;

  insert into public.ride_status_events(
    ride_id,
    ride_request_id,
    actor_user_id,
    actor_role,
    previous_status,
    new_status,
    metadata
  ) values (
    v_ride.id,
    v_ride.ride_request_id,
    v_user,
    'client',
    v_ride.status,
    'payment_dismissed',
    jsonb_build_object(
      'payment_status', v_ride.payment_status,
      'financial_state_changed', false
    )
  );

  return jsonb_build_object(
    'dismissed', true,
    'ride_id', v_ride.id,
    'payment_status', v_ride.payment_status
  );
end;
$$;

revoke all on function public.dismiss_completed_payment_rpc(uuid) from public;
grant execute on function public.dismiss_completed_payment_rpc(uuid) to authenticated;

-- Consulta qualquer transacao vinculada a corrida ou a solicitacao original.
create or replace function public.get_ride_payment_rpc(p_ride_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_driver_id uuid;
  v_ride public.rides;
  v_request public.ride_requests;
  v_transaction public.payment_transactions;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  select id into v_driver_id
  from public.drivers where user_id = v_user limit 1;
  select * into v_ride from public.rides where id = p_ride_id;
  if not found then raise exception 'Corrida nao encontrada.'; end if;
  if not (
    public.is_admin()
    or v_ride.client_id = v_user
    or v_ride.driver_id = v_driver_id
  ) then
    raise exception 'Sem permissao para consultar este pagamento.';
  end if;

  select * into v_request
  from public.ride_requests where id = v_ride.ride_request_id;

  select * into v_transaction
  from public.payment_transactions
  where ride_id = p_ride_id
     or ride_request_id = v_ride.ride_request_id
  order by created_at desc
  limit 1;

  return jsonb_build_object(
    'ride', to_jsonb(v_ride),
    'ride_request', to_jsonb(v_request),
    'transaction', case
      when v_transaction.id is null then null
      else to_jsonb(v_transaction) - 'raw_response'
    end
  );
end;
$$;

grant execute on function public.get_ride_payment_rpc(uuid) to authenticated;

-- Corridas concluidas com pagamento pendente podem ser ocultadas da home pelo
-- cliente sem alterar, excluir ou dar baixa no financeiro.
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
      and client_payment_dismissed_at is null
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

notify pgrst, 'reload schema';
