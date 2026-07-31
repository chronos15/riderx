-- Etapa 10.6
-- Permite trocar a forma de pagamento somente antes do matching e somente
-- depois que a tentativa anterior estiver comprovadamente não liquidada.

create or replace function public.change_pending_ride_payment_rpc(
  p_ride_request_id uuid,
  p_method text,
  p_timing text,
  p_channel text,
  p_cancelled_transaction_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.ride_requests;
  v_transaction public.payment_transactions;
  v_method text := lower(trim(coalesce(p_method, '')));
  v_timing text := lower(trim(coalesce(p_timing, '')));
  v_channel text := lower(trim(coalesce(p_channel, '')));
  v_requires_gateway boolean;
  v_started timestamptz := now();
  v_timeout integer;
  v_offers integer := 0;
begin
  if v_method not in ('pix', 'card', 'cash')
     or v_timing not in ('prepaid', 'postpaid')
     or v_channel not in ('online', 'physical')
     or (v_method = 'cash' and v_channel = 'online')
     or (v_timing = 'postpaid' and v_channel = 'online') then
    raise exception 'Nova forma de pagamento invalida.';
  end if;

  select * into v_request
  from public.ride_requests
  where id = p_ride_request_id
  for update;

  if not found then
    raise exception 'Solicitacao nao encontrada.';
  end if;
  if v_request.status <> 'awaiting_payment' then
    raise exception
      'A forma de pagamento so pode ser alterada antes de encontrar um motorista.';
  end if;
  if exists (
    select 1
    from public.rides
    where ride_request_id = v_request.id
  ) then
    raise exception
      'A forma de pagamento nao pode ser alterada depois do matching.';
  end if;
  if exists (
    select 1
    from public.payment_transactions
    where ride_request_id = v_request.id
      and status in (
        'approved', 'refunded', 'partially_refunded', 'charged_back'
      )
  ) then
    raise exception
      'O pagamento ja foi concluido e nao pode ser alterado.';
  end if;

  if p_cancelled_transaction_id is not null then
    select * into v_transaction
    from public.payment_transactions
    where id = p_cancelled_transaction_id
      and ride_request_id = v_request.id
    for update;

    if not found then
      raise exception 'Tentativa de pagamento nao encontrada.';
    end if;
    if v_transaction.status in (
      'approved', 'refunded', 'partially_refunded', 'charged_back'
    ) then
      raise exception
        'O pagamento foi concluido durante a troca.';
    end if;

    update public.payment_transactions
       set status = 'cancelled',
           status_detail = 'Tentativa cancelada para troca da forma de pagamento.',
           updated_at = now()
     where id = v_transaction.id;
  end if;

  -- Defesa adicional: nenhuma oferta deve sobreviver à troca.
  update public.ride_offers
     set status = 'expired',
         responded_at = coalesce(responded_at, now())
   where ride_request_id = v_request.id
     and status = 'pending';

  v_requires_gateway := v_channel = 'online';
  v_timeout := greatest(
    1,
    coalesce(
      nullif(
        v_request.operation_snapshot ->> 'search_timeout_minutes',
        ''
      )::integer,
      5
    )
  );

  update public.ride_requests
     set payment_method = v_method,
         payment_timing = v_timing,
         payment_channel = v_channel,
         payment_confirmation_mode =
           case when v_requires_gateway then 'gateway' else 'driver' end,
         payment_status =
           case
             when v_requires_gateway then 'pending'
             else 'pending_driver_confirmation'
           end,
         payment_provider =
           case
             when v_requires_gateway then 'mercado_pago'
             else 'driver_physical'
           end,
         payment_reference = null,
         paid_at = null,
         payment_error = null,
         status =
           case when v_requires_gateway then 'awaiting_payment' else 'searching' end,
         search_started_at =
           case when v_requires_gateway then null else v_started end,
         search_expires_at =
           case
             when v_requires_gateway then null
             else v_started + make_interval(mins => v_timeout)
           end,
         updated_at = now(),
         state_version = state_version + 1
   where id = v_request.id
   returning * into v_request;

  if not v_requires_gateway then
    v_offers := public.create_nearby_driver_offers(v_request.id, 12);
  end if;

  insert into public.admin_logs(
    admin_id,
    action,
    entity,
    entity_id,
    metadata
  )
  values (
    v_request.client_id,
    'client_pending_payment_changed',
    'ride_requests',
    v_request.id,
    jsonb_build_object(
      'method', v_method,
      'timing', v_timing,
      'channel', v_channel,
      'cancelled_transaction_id', p_cancelled_transaction_id,
      'offers_count', coalesce(v_offers, 0)
    )
  );

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'requires_payment', v_requires_gateway,
    'offers_count', coalesce(v_offers, 0),
    'cancelled_transaction_id', p_cancelled_transaction_id
  );
end;
$$;

revoke all on function public.change_pending_ride_payment_rpc(
  uuid, text, text, text, uuid
) from public;
revoke all on function public.change_pending_ride_payment_rpc(
  uuid, text, text, text, uuid
) from anon, authenticated;
grant execute on function public.change_pending_ride_payment_rpc(
  uuid, text, text, text, uuid
) to service_role;

notify pgrst, 'reload schema';
