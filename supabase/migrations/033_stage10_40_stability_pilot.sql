-- Rider X — Etapa 10.40
-- Estabilização financeira, telemetria confiável e Stripe-only.

-- Soma somente pares de GPS plausíveis para impedir que jitter, saltos ou
-- amostras muito imprecisas aumentem o valor final da corrida.
create or replace function public.calculate_filtered_ride_distance_km(
  p_ride_id uuid,
  p_started_at timestamptz
)
returns numeric
language sql
stable
security definer
set search_path = public, extensions
as $$
  with ordered as (
    select
      id,
      location,
      coalesce(recorded_at, created_at) as sample_at,
      accuracy_m,
      speed_mps,
      lag(location) over (order by coalesce(recorded_at, created_at), created_at, id) as previous_location,
      lag(coalesce(recorded_at, created_at)) over (order by coalesce(recorded_at, created_at), created_at, id) as previous_at
    from public.ride_locations
    where ride_id = p_ride_id
      and coalesce(recorded_at, created_at) >= p_started_at
  ), segments as (
    select
      st_distance(location, previous_location) as distance_m,
      extract(epoch from (sample_at - previous_at)) as elapsed_s,
      accuracy_m,
      speed_mps
    from ordered
    where previous_location is not null
      and previous_at is not null
  )
  select round((coalesce(sum(distance_m) filter (
    where elapsed_s > 0
      and elapsed_s <= 120
      and (accuracy_m is null or accuracy_m <= 80)
      and (speed_mps is null or speed_mps <= 70)
      and distance_m <= 250
      and distance_m <= (elapsed_s * 55 + 30)
  ), 0) / 1000)::numeric, 2)
  from segments;
$$;

revoke all on function public.calculate_filtered_ride_distance_km(uuid, timestamptz) from public, anon, authenticated;

-- O RPC legado de solicitação ainda preenchia mercado_pago. Este trigger roda
-- por último e garante o provedor correto em qualquer caminho de escrita.
create or replace function public.normalize_stripe_only_provider()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.payment_channel = 'online' then
    new.payment_provider := 'stripe';
  elsif new.payment_channel = 'physical' then
    new.payment_provider := 'driver_physical';
  end if;
  return new;
end;
$$;

drop trigger if exists zzz_normalize_stripe_provider_request on public.ride_requests;
create trigger zzz_normalize_stripe_provider_request
before insert or update of payment_method, payment_timing, payment_channel, payment_provider
on public.ride_requests
for each row execute function public.normalize_stripe_only_provider();

drop trigger if exists zzz_normalize_stripe_provider_ride on public.rides;
create trigger zzz_normalize_stripe_provider_ride
before insert or update of payment_method, payment_timing, payment_channel, payment_provider
on public.rides
for each row execute function public.normalize_stripe_only_provider();

update public.ride_requests
set payment_provider = case when payment_channel = 'online' then 'stripe' else 'driver_physical' end,
    updated_at = now()
where payment_provider = 'mercado_pago';

update public.rides
set payment_provider = case when payment_channel = 'online' then 'stripe' else 'driver_physical' end,
    updated_at = now()
where payment_provider = 'mercado_pago';

-- Corrige também o normalizador executado no fechamento da corrida.
create or replace function public.normalize_hybrid_payment_on_finish()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_transaction public.payment_transactions;
begin
  if new.status = 'completed' and old.status is distinct from 'completed' then
    select * into v_transaction
    from public.payment_transactions
    where (ride_id = new.id or ride_request_id = new.ride_request_id)
      and status = 'approved'
      and payment_purpose = 'ride_fare'
    order by created_at desc
    limit 1;

    if found then
      new.payment_status := 'paid';
      new.payment_provider := 'stripe';
      new.payment_reference := v_transaction.provider_payment_id;
      new.payment_confirmed_by := v_transaction.confirmed_by;
      new.payment_confirmed_at := coalesce(v_transaction.paid_at, now());
      new.paid_at := coalesce(v_transaction.paid_at, new.paid_at, now());
    elsif old.payment_channel = 'physical' then
      new.payment_status := 'pending_driver_confirmation';
      new.payment_provider := 'driver_physical';
      new.payment_reference := null;
      new.paid_at := null;
    else
      -- Online é obrigatoriamente pré-pago. Se chegar aqui, permanece pendente
      -- para conciliação, mas nunca volta ao provedor removido.
      new.payment_status := 'pending';
      new.payment_provider := 'stripe';
    end if;
  end if;
  return new;
end;
$$;

create or replace function public.finish_ride_rpc(
  p_ride_id uuid,
  p_distance_km numeric default null,
  p_duration_min integer default null,
  p_finish_lat double precision default null,
  p_finish_lng double precision default null,
  p_finish_reason_code text default null,
  p_finish_reason_text text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_ride public.rides;
  v_tracked_distance numeric(10,2);
  v_distance numeric(10,2);
  v_duration integer;
  v_snapshot jsonb;
  v_base_fare numeric(12,2);
  v_price_per_km numeric(12,2);
  v_price_per_minute numeric(12,2);
  v_minimum_fare numeric(12,2);
  v_rate_multiplier numeric(10,4);
  v_minimum_multiplier numeric(10,4);
  v_region_multiplier numeric(10,4);
  v_platform_fee_percent numeric(5,2);
  v_price numeric(12,2);
  v_fee numeric(12,2);
  v_earning numeric(12,2);
  v_finish_lat double precision;
  v_finish_lng double precision;
  v_destination_distance_m numeric(10,2);
  v_reason_code text := lower(trim(coalesce(p_finish_reason_code, '')));
  v_reason_text text := nullif(trim(coalesce(p_finish_reason_text, '')), '');
begin
  if v_user_id is null then raise exception 'Usuário não autenticado.'; end if;

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  limit 1;
  if not found then raise exception 'Motorista não encontrado.'; end if;

  select * into v_ride
  from public.rides
  where id = p_ride_id
  for update;

  if not found or v_ride.driver_id <> v_driver.id then
    raise exception 'Corrida inválida.';
  end if;
  if v_ride.status <> 'in_progress' then
    raise exception 'A corrida não está em andamento.';
  end if;

  v_finish_lat := coalesce(p_finish_lat, v_driver.current_lat);
  v_finish_lng := coalesce(p_finish_lng, v_driver.current_lng);
  if v_finish_lat is null or v_finish_lng is null then
    raise exception 'Não foi possível validar sua localização. Atualize o GPS e tente novamente.';
  end if;
  if v_finish_lat not between -90 and 90 or v_finish_lng not between -180 and 180 then
    raise exception 'Localização de finalização inválida.';
  end if;
  if v_ride.destination_lat is null or v_ride.destination_lng is null then
    raise exception 'O destino da corrida não possui coordenadas válidas.';
  end if;

  if v_reason_code not in ('client_requested', 'other') then
    raise exception 'Confirme o motivo da finalização: cliente solicitou ou outros.';
  end if;
  if v_reason_code = 'other' and v_reason_text is null then
    raise exception 'Descreva o motivo da finalização.';
  end if;

  v_destination_distance_m := round(st_distance(
    st_setsrid(st_makepoint(v_finish_lng, v_finish_lat), 4326)::geography,
    st_setsrid(st_makepoint(v_ride.destination_lng, v_ride.destination_lat), 4326)::geography
  )::numeric, 2);

  select public.calculate_filtered_ride_distance_km(
    p_ride_id,
    coalesce(v_ride.started_at, v_ride.created_at)
  ) into v_tracked_distance;

  v_distance := greatest(.10, coalesce(nullif(v_tracked_distance, 0), p_distance_km, v_ride.distance_km, .10));
  v_duration := greatest(1, coalesce(
    case
      when v_ride.started_at is not null
      then ceil(extract(epoch from (now() - v_ride.started_at)) / 60)::integer
      else null
    end,
    p_duration_min,
    v_ride.duration_min,
    1
  ));

  v_snapshot := v_ride.fare_snapshot;
  if v_snapshot is null then
    v_snapshot := public.calculate_category_fare(
      v_ride.vehicle_category,
      v_distance,
      v_duration,
      v_ride.pickup_lat,
      v_ride.pickup_lng,
      null
    );
  end if;

  v_base_fare := coalesce(nullif(v_snapshot ->> 'base_fare', '')::numeric, 0);
  v_price_per_km := coalesce(nullif(v_snapshot ->> 'price_per_km', '')::numeric, 0);
  v_price_per_minute := coalesce(nullif(v_snapshot ->> 'price_per_minute', '')::numeric, 0);
  v_minimum_fare := coalesce(
    nullif(v_snapshot ->> 'configured_minimum_fare', '')::numeric,
    nullif(v_snapshot ->> 'minimum_fare', '')::numeric,
    0
  );
  v_rate_multiplier := greatest(.01, coalesce(nullif(v_snapshot ->> 'rate_multiplier', '')::numeric, 1));
  v_minimum_multiplier := greatest(.01, coalesce(nullif(v_snapshot ->> 'minimum_multiplier', '')::numeric, 1));
  v_region_multiplier := greatest(.01, coalesce(nullif(v_snapshot ->> 'region_multiplier', '')::numeric, 1));
  v_platform_fee_percent := greatest(0, coalesce(nullif(v_snapshot ->> 'platform_fee_percent', '')::numeric, 15));

  v_price := round((greatest(
    v_minimum_fare * v_minimum_multiplier,
    (v_base_fare + v_distance * v_price_per_km + v_duration * v_price_per_minute) * v_rate_multiplier
  ) * v_region_multiplier)::numeric, 2);
  v_fee := round((v_price * v_platform_fee_percent / 100)::numeric, 2);
  v_earning := greatest(0, v_price - v_fee);

  update public.rides
     set status = 'completed',
         finished_at = now(),
         actual_distance_km = v_distance,
         actual_duration_min = v_duration,
         distance_km = v_distance,
         duration_min = v_duration,
         final_price = v_price,
         platform_fee = v_fee,
         driver_earning = v_earning,
         fare_snapshot = v_snapshot,
         finish_lat = v_finish_lat,
         finish_lng = v_finish_lng,
         distance_to_destination_m = v_destination_distance_m,
         early_finish = v_destination_distance_m > 50,
         finish_reason_code = v_reason_code,
         finish_reason_text = v_reason_text,
         finish_requested_at = now(),
         payment_status = case
           when payment_channel = 'physical' then 'pending_driver_confirmation'
           when payment_status = 'paid' then 'paid'
           else 'pending'
         end,
         payment_provider = case
           when payment_channel = 'physical' then 'driver_physical'
           else 'stripe'
         end,
         payment_reference = case
           when payment_channel = 'physical' then null
           else payment_reference
         end,
         paid_at = case
           when payment_channel = 'physical' then null
           else paid_at
         end,
         payment_error = null,
         last_status_at = now(),
         state_version = state_version + 1,
         updated_at = now()
   where id = p_ride_id
   returning * into v_ride;

  update public.ride_requests
     set status = 'completed',
         completed_at = now(),
         state_version = state_version + 1,
         updated_at = now()
   where id = v_ride.ride_request_id;

  update public.drivers
     set is_online = true,
         total_trips = coalesce(total_trips, 0) + 1,
         updated_at = now()
   where id = v_driver.id;

  insert into public.ride_status_events (
    ride_id, ride_request_id, actor_user_id, actor_role,
    previous_status, new_status, metadata
  ) values (
    v_ride.id, v_ride.ride_request_id, v_user_id, 'driver',
    'in_progress', 'finish_audit',
    jsonb_build_object(
      'finish_lat', v_finish_lat,
      'finish_lng', v_finish_lng,
      'distance_to_destination_m', v_destination_distance_m,
      'early_finish', v_destination_distance_m > 50,
      'reason_code', v_reason_code,
      'reason_text', v_reason_text
    )
  );

  return jsonb_build_object(
    'ride', to_jsonb(v_ride) - 'boarding_code',
    'finish_audit', jsonb_build_object(
      'distance_to_destination_m', v_destination_distance_m,
      'early_finish', v_destination_distance_m > 50,
      'reason_code', v_reason_code
    )
  );
end;
$$;

revoke all on function public.finish_ride_rpc(
  uuid, numeric, integer, double precision, double precision, text, text
) from public;
grant execute on function public.finish_ride_rpc(
  uuid, numeric, integer, double precision, double precision, text, text
) to authenticated;

notify pgrst, 'reload schema';
