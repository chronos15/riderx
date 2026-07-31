-- RiderX Hotfix 10.40.37
-- Agendamento persistente, passageiro alternativo e endurecimento da revisão de rota.

create extension if not exists pgcrypto;
create extension if not exists postgis;

alter table public.ride_requests
  add column if not exists passenger_name text,
  add column if not exists passenger_phone text,
  add column if not exists scheduled_for timestamptz,
  add column if not exists schedule_status text not null default 'not_scheduled',
  add column if not exists schedule_confirmation_status text not null default 'not_required',
  add column if not exists schedule_reminder_sent_at timestamptz,
  add column if not exists schedule_confirmed_at timestamptz,
  add column if not exists schedule_declined_at timestamptz,
  add column if not exists schedule_started_at timestamptz,
  add column if not exists schedule_last_attempt_at timestamptz,
  add column if not exists schedule_attempts integer not null default 0,
  add column if not exists schedule_error text;

alter table public.rides
  add column if not exists passenger_name text,
  add column if not exists passenger_phone text;

alter table public.ride_requests
  drop constraint if exists ride_requests_status_check;
alter table public.ride_requests
  add constraint ride_requests_status_check
  check (status in (
    'scheduled', 'awaiting_payment', 'searching', 'queued', 'accepted',
    'driver_arriving', 'driver_arrived', 'in_progress', 'completed',
    'cancelled', 'expired'
  ));

alter table public.ride_requests
  drop constraint if exists ride_requests_schedule_status_check;
alter table public.ride_requests
  add constraint ride_requests_schedule_status_check
  check (schedule_status in (
    'not_scheduled', 'scheduled', 'confirmed', 'processing', 'started',
    'payment_required', 'blocked', 'declined', 'cancelled', 'failed', 'expired'
  ));

alter table public.ride_requests
  drop constraint if exists ride_requests_schedule_confirmation_check;
alter table public.ride_requests
  add constraint ride_requests_schedule_confirmation_check
  check (schedule_confirmation_status in (
    'not_required', 'pending', 'confirmed', 'declined'
  ));

-- Agendas futuras não ocupam a trava da corrida ativa. O mesmo cliente pode
-- salvar várias agendas, mas só uma solicitação pode estar em matching/corrida.
drop index if exists public.uq_active_ride_request_per_client;
create unique index uq_active_ride_request_per_client
  on public.ride_requests(client_id)
  where status in (
    'awaiting_payment', 'searching', 'queued', 'accepted',
    'driver_arriving', 'driver_arrived', 'in_progress'
  );

create index if not exists idx_ride_requests_schedule_due
  on public.ride_requests(scheduled_for, schedule_status)
  where status = 'scheduled';
create index if not exists idx_ride_requests_schedule_client
  on public.ride_requests(client_id, scheduled_for desc)
  where scheduled_for is not null;

create table if not exists public.saved_ride_passengers (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  name text not null,
  phone text not null,
  normalized_phone text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(user_id, normalized_phone)
);

alter table public.saved_ride_passengers enable row level security;
drop policy if exists saved_ride_passengers_owner_select on public.saved_ride_passengers;
create policy saved_ride_passengers_owner_select
on public.saved_ride_passengers for select to authenticated
using (user_id = auth.uid() or public.is_admin());
drop policy if exists saved_ride_passengers_owner_insert on public.saved_ride_passengers;
create policy saved_ride_passengers_owner_insert
on public.saved_ride_passengers for insert to authenticated
with check (user_id = auth.uid() or public.is_admin());
drop policy if exists saved_ride_passengers_owner_update on public.saved_ride_passengers;
create policy saved_ride_passengers_owner_update
on public.saved_ride_passengers for update to authenticated
using (user_id = auth.uid() or public.is_admin())
with check (user_id = auth.uid() or public.is_admin());
drop policy if exists saved_ride_passengers_owner_delete on public.saved_ride_passengers;
create policy saved_ride_passengers_owner_delete
on public.saved_ride_passengers for delete to authenticated
using (user_id = auth.uid() or public.is_admin());

create or replace function public.normalize_ride_passenger_phone(p_phone text)
returns text language sql immutable as $$
  select regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
$$;

create or replace function public.list_my_ride_passengers_rpc()
returns setof public.saved_ride_passengers
language sql security definer set search_path = public as $$
  select p.*
  from public.saved_ride_passengers p
  where p.user_id = auth.uid()
  order by p.updated_at desc, p.name;
$$;

grant execute on function public.list_my_ride_passengers_rpc() to authenticated;

create or replace function public.save_my_ride_passenger_rpc(
  p_name text,
  p_phone text
)
returns public.saved_ride_passengers
language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := auth.uid();
  v_name text := trim(coalesce(p_name, ''));
  v_phone text := trim(coalesce(p_phone, ''));
  v_normalized text := public.normalize_ride_passenger_phone(p_phone);
  v_row public.saved_ride_passengers;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  if length(v_name) < 2 or length(v_name) > 100 then
    raise exception 'Informe um nome valido.';
  end if;
  if length(v_normalized) < 10 or length(v_normalized) > 15 then
    raise exception 'Informe um telefone valido.';
  end if;

  insert into public.saved_ride_passengers(user_id, name, phone, normalized_phone)
  values (v_user, v_name, v_phone, v_normalized)
  on conflict (user_id, normalized_phone)
  do update set name = excluded.name, phone = excluded.phone, updated_at = now()
  returning * into v_row;
  return v_row;
end;
$$;

grant execute on function public.save_my_ride_passenger_rpc(text, text) to authenticated;

create or replace function public.delete_my_ride_passenger_rpc(p_passenger_id uuid)
returns boolean
language plpgsql security definer set search_path = public as $$
declare v_deleted integer;
begin
  delete from public.saved_ride_passengers
  where id = p_passenger_id and user_id = auth.uid();
  get diagnostics v_deleted = row_count;
  return v_deleted > 0;
end;
$$;

grant execute on function public.delete_my_ride_passenger_rpc(uuid) to authenticated;

-- Acrescenta o passageiro sem duplicar a lógica consolidada de tarifa/matching.
create or replace function public.request_ride_with_passenger_rpc(
  p_pickup_address text,
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_address text,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_payment_method text default 'cash',
  p_payment_timing text default 'postpaid',
  p_payment_channel text default 'physical',
  p_city text default null,
  p_vehicle_category text default 'x_compact',
  p_estimated_distance_km numeric default null,
  p_estimated_duration_min integer default null,
  p_passenger_name text default null,
  p_passenger_phone text default null
)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  v_result jsonb;
  v_request_id uuid;
  v_request public.ride_requests;
  v_name text := nullif(trim(coalesce(p_passenger_name, '')), '');
  v_phone text := nullif(trim(coalesce(p_passenger_phone, '')), '');
begin
  if v_name is not null and (length(v_name) < 2 or length(v_name) > 100) then
    raise exception 'Nome do passageiro invalido.';
  end if;
  if v_name is not null and
     length(public.normalize_ride_passenger_phone(v_phone)) not between 10 and 15 then
    raise exception 'Telefone do passageiro invalido.';
  end if;

  v_result := public.request_ride_rpc(
    p_pickup_address, p_pickup_lat, p_pickup_lng,
    p_destination_address, p_destination_lat, p_destination_lng,
    p_payment_method, p_payment_timing, p_payment_channel,
    p_city, p_vehicle_category, p_estimated_distance_km,
    p_estimated_duration_min
  );
  v_request_id := (v_result -> 'ride_request' ->> 'id')::uuid;

  update public.ride_requests
     set passenger_name = v_name,
         passenger_phone = case when v_name is null then null else v_phone end,
         updated_at = now()
   where id = v_request_id
   returning * into v_request;

  return jsonb_set(v_result, '{ride_request}', to_jsonb(v_request), true);
end;
$$;

grant execute on function public.request_ride_with_passenger_rpc(
  text,double precision,double precision,text,double precision,double precision,
  text,text,text,text,text,numeric,integer,text,text
) to authenticated;

create or replace function public.create_scheduled_ride_rpc(
  p_pickup_address text,
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_address text,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_payment_method text,
  p_payment_timing text,
  p_payment_channel text,
  p_city text,
  p_vehicle_category text,
  p_estimated_distance_km numeric,
  p_estimated_duration_min integer,
  p_scheduled_for timestamptz,
  p_passenger_name text default null,
  p_passenger_phone text default null
)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  v_result jsonb;
  v_request_id uuid;
  v_request public.ride_requests;
  v_offers_expired integer := 0;
begin
  if p_scheduled_for is null or p_scheduled_for < now() + interval '20 minutes' then
    raise exception 'A viagem deve ser agendada com pelo menos 20 minutos de antecedencia.';
  end if;
  if p_scheduled_for > now() + interval '90 days' then
    raise exception 'A viagem pode ser agendada com no maximo 90 dias de antecedencia.';
  end if;

  -- A chamada ocorre na mesma transação. Ofertas físicas eventualmente criadas
  -- pelo RPC consolidado são expiradas antes do commit e nunca ficam visíveis.
  v_result := public.request_ride_with_passenger_rpc(
    p_pickup_address, p_pickup_lat, p_pickup_lng,
    p_destination_address, p_destination_lat, p_destination_lng,
    p_payment_method, p_payment_timing, p_payment_channel,
    p_city, p_vehicle_category, p_estimated_distance_km,
    p_estimated_duration_min, p_passenger_name, p_passenger_phone
  );
  v_request_id := (v_result -> 'ride_request' ->> 'id')::uuid;

  update public.ride_offers
     set status = 'expired', responded_at = coalesce(responded_at, now())
   where ride_request_id = v_request_id and status = 'pending';
  get diagnostics v_offers_expired = row_count;

  update public.ride_requests
     set status = 'scheduled',
         scheduled_for = p_scheduled_for,
         schedule_status = 'scheduled',
         schedule_confirmation_status = 'pending',
         schedule_reminder_sent_at = null,
         schedule_confirmed_at = null,
         schedule_declined_at = null,
         schedule_started_at = null,
         schedule_last_attempt_at = null,
         schedule_attempts = 0,
         schedule_error = null,
         search_started_at = null,
         search_expires_at = null,
         selected_driver_id = null,
         updated_at = now(),
         state_version = state_version + 1
   where id = v_request_id
   returning * into v_request;

  return jsonb_set(
    jsonb_set(v_result, '{ride_request}', to_jsonb(v_request), true),
    '{offers_count}', '0'::jsonb, true
  ) || jsonb_build_object(
    'scheduled', true,
    'requires_payment',
      v_request.payment_channel = 'online' and v_request.payment_timing = 'prepaid',
    'offers_expired_before_commit', v_offers_expired
  );
end;
$$;

grant execute on function public.create_scheduled_ride_rpc(
  text,double precision,double precision,text,double precision,double precision,
  text,text,text,text,text,numeric,integer,timestamptz,text,text
) to authenticated;

create or replace function public.list_my_scheduled_rides_rpc()
returns setof public.ride_requests
language sql security definer set search_path = public as $$
  select rr.* from public.ride_requests rr
  where rr.client_id = auth.uid()
    and rr.scheduled_for is not null
    and rr.status in ('scheduled','cancelled','expired')
  order by rr.scheduled_for desc;
$$;

grant execute on function public.list_my_scheduled_rides_rpc() to authenticated;

create or replace function public.respond_scheduled_ride_rpc(
  p_ride_request_id uuid,
  p_client_id uuid,
  p_keep boolean
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_request public.ride_requests;
begin
  select * into v_request from public.ride_requests
  where id = p_ride_request_id and client_id = p_client_id
  for update;
  if not found then raise exception 'Viagem agendada nao encontrada.'; end if;
  if v_request.status <> 'scheduled' then
    return jsonb_build_object('ride_request', to_jsonb(v_request), 'already_closed', true);
  end if;

  if p_keep then
    update public.ride_requests
       set schedule_status = 'confirmed',
           schedule_confirmation_status = 'confirmed',
           schedule_confirmed_at = now(),
           schedule_error = null,
           updated_at = now(),
           state_version = state_version + 1
     where id = v_request.id returning * into v_request;
  else
    update public.ride_requests
       set status = 'cancelled',
           schedule_status = 'declined',
           schedule_confirmation_status = 'declined',
           schedule_declined_at = now(),
           cancelled_at = coalesce(cancelled_at, now()),
           cancel_reason = coalesce(cancel_reason, 'Viagem agendada removida pelo cliente.'),
           updated_at = now(),
           state_version = state_version + 1
     where id = v_request.id returning * into v_request;
  end if;
  return jsonb_build_object('ride_request', to_jsonb(v_request), 'kept', p_keep);
end;
$$;

revoke all on function public.respond_scheduled_ride_rpc(uuid,uuid,boolean)
  from public, anon, authenticated;
grant execute on function public.respond_scheduled_ride_rpc(uuid,uuid,boolean)
  to service_role;

create or replace function public.activate_scheduled_ride_rpc(p_ride_request_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_request public.ride_requests;
  v_started timestamptz := now();
  v_timeout integer;
  v_offers integer := 0;
begin
  select * into v_request from public.ride_requests
  where id = p_ride_request_id for update;
  if not found then raise exception 'Viagem agendada nao encontrada.'; end if;
  if v_request.status <> 'scheduled' then
    return jsonb_build_object('ride_request',to_jsonb(v_request),'activated',false,'reason','already_closed');
  end if;
  if v_request.scheduled_for is null or v_request.scheduled_for > now() then
    return jsonb_build_object('ride_request',to_jsonb(v_request),'activated',false,'reason','not_due');
  end if;
  if v_request.schedule_confirmation_status = 'declined' then
    return jsonb_build_object('ride_request',to_jsonb(v_request),'activated',false,'reason','declined');
  end if;
  if v_request.schedule_confirmation_status <> 'confirmed' then
    update public.ride_requests
       set schedule_status = 'scheduled',
           schedule_error = 'Aguardando confirmacao do cliente.',
           schedule_last_attempt_at = now(),
           schedule_attempts = schedule_attempts + 1,
           updated_at = now()
     where id = v_request.id returning * into v_request;
    return jsonb_build_object(
      'ride_request',to_jsonb(v_request),
      'activated',false,
      'reason','confirmation_required'
    );
  end if;

  update public.ride_requests
     set schedule_last_attempt_at = now(),
         schedule_attempts = schedule_attempts + 1,
         schedule_status = 'processing',
         updated_at = now()
   where id = v_request.id returning * into v_request;

  if v_request.payment_channel = 'online' and v_request.payment_timing = 'prepaid'
     and v_request.payment_status not in ('paid','approved') then
    update public.ride_requests
       set schedule_status = 'payment_required',
           schedule_error = 'Pagamento online ainda nao aprovado.',
           updated_at = now()
     where id = v_request.id returning * into v_request;
    return jsonb_build_object('ride_request',to_jsonb(v_request),'activated',false,'reason','payment_required');
  end if;

  if exists (
    select 1 from public.ride_requests other
    where other.client_id = v_request.client_id
      and other.id <> v_request.id
      and other.status in (
        'awaiting_payment','searching','queued','accepted','driver_arriving',
        'driver_arrived','in_progress'
      )
  ) then
    update public.ride_requests
       set schedule_status = 'blocked',
           schedule_error = 'O cliente possui outra corrida ativa.',
           updated_at = now()
     where id = v_request.id returning * into v_request;
    return jsonb_build_object('ride_request',to_jsonb(v_request),'activated',false,'reason','active_ride');
  end if;

  v_timeout := greatest(
    1,
    coalesce(nullif(v_request.operation_snapshot ->> 'search_timeout_minutes','')::integer, 5)
  );
  update public.ride_requests
     set status = 'searching',
         schedule_status = 'started',
         schedule_confirmation_status = 'confirmed',
         schedule_confirmed_at = coalesce(schedule_confirmed_at, now()),
         schedule_started_at = now(),
         schedule_error = null,
         search_started_at = v_started,
         search_expires_at = v_started + make_interval(mins => v_timeout),
         updated_at = now(),
         state_version = state_version + 1
   where id = v_request.id returning * into v_request;

  v_offers := public.create_nearby_driver_offers(v_request.id, 12);
  return jsonb_build_object(
    'ride_request',to_jsonb(v_request),
    'activated',true,
    'offers_count',coalesce(v_offers,0)
  );
end;
$$;

revoke all on function public.activate_scheduled_ride_rpc(uuid)
  from public, anon, authenticated;
grant execute on function public.activate_scheduled_ride_rpc(uuid) to service_role;

-- Pagamento antecipado de agenda apenas quita a solicitação. O matching fica
-- reservado para o processador no horário programado.
create or replace function public.activate_paid_ride_request_rpc(
  p_ride_request_id uuid,
  p_transaction_id uuid
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_request public.ride_requests;
  v_transaction public.payment_transactions;
  v_started timestamptz := now();
  v_timeout integer;
  v_offers integer := 0;
  v_activated boolean := false;
begin
  select * into v_transaction from public.payment_transactions
  where id = p_transaction_id and ride_request_id = p_ride_request_id
  for update;
  if not found or v_transaction.status <> 'approved' then
    raise exception 'O pagamento ainda nao foi aprovado.';
  end if;

  select * into v_request from public.ride_requests
  where id = p_ride_request_id for update;
  if not found then raise exception 'Solicitacao nao encontrada.'; end if;

  update public.ride_requests
     set payment_status = 'paid',
         payment_provider = v_transaction.provider,
         payment_reference = v_transaction.provider_payment_id,
         paid_at = coalesce(v_transaction.paid_at, now()),
         payment_error = null,
         schedule_error = case when status = 'scheduled' then null else schedule_error end,
         updated_at = now()
   where id = v_request.id returning * into v_request;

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
     where id = v_request.id returning * into v_request;
    v_offers := public.create_nearby_driver_offers(v_request.id, 12);
  end if;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'offers_count', coalesce(v_offers,0),
    'activated', v_activated,
    'scheduled', v_request.status = 'scheduled'
  );
end;
$$;

revoke all on function public.activate_paid_ride_request_rpc(uuid,uuid)
  from public, authenticated;
grant execute on function public.activate_paid_ride_request_rpc(uuid,uuid)
  to service_role;

create or replace function public.copy_passenger_to_ride()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_request public.ride_requests;
begin
  select * into v_request from public.ride_requests where id = new.ride_request_id;
  new.passenger_name := v_request.passenger_name;
  new.passenger_phone := v_request.passenger_phone;
  return new;
end;
$$;

drop trigger if exists trg_copy_passenger_to_ride on public.rides;
create trigger trg_copy_passenger_to_ride
before insert on public.rides
for each row execute function public.copy_passenger_to_ride();

-- A tabela é pequena e útil para sincronizar a lista entre dispositivos.
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'saved_ride_passengers'
  ) then
    alter publication supabase_realtime add table public.saved_ride_passengers;
  end if;
end $$;

notify pgrst, 'reload schema';
