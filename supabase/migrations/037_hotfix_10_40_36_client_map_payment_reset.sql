-- Hotfix 10.40.36
-- 1) Pausa o matching de forma atômica antes de trocar o pagamento.
-- 2) Permite a troca enquanto a solicitação ainda está searching.
-- 3) Mantém a regra rígida: depois que existir rides, a troca é proibida.

create or replace function public.prepare_pending_ride_payment_change_rpc(
  p_ride_request_id uuid,
  p_client_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.ride_requests;
  v_expired_offers integer := 0;
begin
  select * into v_request
  from public.ride_requests
  where id = p_ride_request_id
    and client_id = p_client_id
  for update;

  if not found then
    raise exception 'Solicitacao nao encontrada.';
  end if;

  if v_request.status not in ('awaiting_payment', 'searching') then
    raise exception 'A forma de pagamento so pode ser alterada antes de um motorista aceitar.';
  end if;

  if exists (
    select 1 from public.rides where ride_request_id = v_request.id
  ) then
    raise exception 'A forma de pagamento nao pode ser alterada depois do matching.';
  end if;

  update public.ride_offers
     set status = 'expired',
         responded_at = coalesce(responded_at, now())
   where ride_request_id = v_request.id
     and status = 'pending';
  get diagnostics v_expired_offers = row_count;

  update public.ride_requests
     set status = 'awaiting_payment',
         search_started_at = null,
         search_expires_at = null,
         updated_at = now(),
         state_version = state_version + 1
   where id = v_request.id
   returning * into v_request;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'matching_paused', true,
    'expired_offers', v_expired_offers
  );
end;
$$;

revoke all on function public.prepare_pending_ride_payment_change_rpc(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.prepare_pending_ride_payment_change_rpc(uuid, uuid)
  to service_role;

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
    raise exception 'A troca de pagamento precisa pausar o matching antes de continuar.';
  end if;
  if exists (
    select 1 from public.rides where ride_request_id = v_request.id
  ) then
    raise exception 'A forma de pagamento nao pode ser alterada depois do matching.';
  end if;

  -- Uma transacao aprovada ou parcialmente estornada ainda representa saldo
  -- financeiro do cliente e nunca pode ser substituida. O Edge Function faz
  -- o estorno integral antes de chegar aqui.
  if exists (
    select 1
    from public.payment_transactions
    where ride_request_id = v_request.id
      and status in ('approved', 'partially_refunded', 'charged_back')
  ) then
    raise exception 'O pagamento anterior ainda possui saldo e nao pode ser substituido.';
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
    if v_transaction.status in ('approved', 'partially_refunded', 'charged_back') then
      raise exception 'O pagamento foi concluido durante a troca.';
    end if;

    if v_transaction.status not in ('refunded', 'cancelled') then
      update public.payment_transactions
         set status = 'cancelled',
             status_detail = 'Tentativa cancelada para troca da forma de pagamento.',
             updated_at = now()
       where id = v_transaction.id;
    end if;
  end if;

  update public.ride_offers
     set status = 'expired',
         responded_at = coalesce(responded_at, now())
   where ride_request_id = v_request.id
     and status = 'pending';

  v_requires_gateway := v_channel = 'online';
  v_timeout := greatest(
    1,
    coalesce(
      nullif(v_request.operation_snapshot ->> 'search_timeout_minutes', '')::integer,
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
           case when v_requires_gateway then 'pending'
                else 'pending_driver_confirmation' end,
         payment_provider =
           case when v_requires_gateway then 'stripe'
                else 'driver_physical' end,
         payment_reference = null,
         paid_at = null,
         payment_error = null,
         payment_refunded_amount = 0,
         payment_retained_amount = 0,
         refunded_at = null,
         status =
           case when v_requires_gateway then 'awaiting_payment'
                else 'searching' end,
         search_started_at =
           case when v_requires_gateway then null else v_started end,
         search_expires_at =
           case when v_requires_gateway then null
                else v_started + make_interval(mins => v_timeout) end,
         updated_at = now(),
         state_version = state_version + 1
   where id = v_request.id
   returning * into v_request;

  if not v_requires_gateway then
    v_offers := public.create_nearby_driver_offers(v_request.id, 12);
  end if;

  insert into public.admin_logs(
    admin_id, action, entity, entity_id, metadata
  ) values (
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
) from public, anon, authenticated;
grant execute on function public.change_pending_ride_payment_rpc(
  uuid, text, text, text, uuid
) to service_role;

notify pgrst, 'reload schema';
