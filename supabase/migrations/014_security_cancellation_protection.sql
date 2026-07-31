-- Etapa 7 - Segurança, cancelamentos e proteção da corrida
-- Requer migrations 001..013.

create extension if not exists pgcrypto;

-- =====================================================
-- Configuração e metadados de cancelamento
-- =====================================================

alter table public.ride_requests
  add column if not exists cancelled_by_user_id uuid references public.profiles(id),
  add column if not exists cancellation_actor_role text,
  add column if not exists cancellation_reason_code text,
  add column if not exists cancellation_fee numeric(12,2) not null default 0,
  add column if not exists cancellation_fee_status text not null default 'not_applicable';

alter table public.rides
  add column if not exists cancelled_by_user_id uuid references public.profiles(id),
  add column if not exists cancellation_actor_role text,
  add column if not exists cancellation_reason_code text,
  add column if not exists cancellation_fee numeric(12,2) not null default 0,
  add column if not exists cancellation_fee_status text not null default 'not_applicable',
  add column if not exists emergency_active boolean not null default false,
  add column if not exists safety_status text not null default 'normal';

create table if not exists public.ride_safety_settings (
  id smallint primary key default 1 check (id = 1),
  client_arriving_grace_minutes integer not null default 2,
  client_arriving_fee numeric(12,2) not null default 5.00,
  client_arrived_fee numeric(12,2) not null default 7.00,
  share_token_hours integer not null default 24,
  active boolean not null default true,
  updated_at timestamptz not null default now()
);

insert into public.ride_safety_settings(id)
values (1)
on conflict (id) do nothing;

create table if not exists public.ride_cancellation_reasons (
  code text primary key,
  actor_role text not null check (actor_role in ('client','driver','both')),
  title text not null,
  description text,
  allowed_statuses text[] not null default array['searching','driver_arriving','driver_arrived']::text[],
  safety_related boolean not null default false,
  requires_detail boolean not null default false,
  sort_order integer not null default 100,
  active boolean not null default true
);

insert into public.ride_cancellation_reasons(code, actor_role, title, description, allowed_statuses, safety_related, requires_detail, sort_order)
values
  ('changed_mind','client','Mudei de ideia','Não preciso mais da corrida.',array['searching','driver_arriving','driver_arrived'],false,false,10),
  ('wrong_pickup','client','Local de partida incorreto','Escolhi o ponto errado.',array['searching','driver_arriving','driver_arrived'],false,false,20),
  ('driver_too_far','client','Motorista está muito distante','O tempo de chegada ficou maior que o esperado.',array['driver_arriving'],false,false,30),
  ('driver_not_moving','client','Motorista não está se aproximando','O veículo parece parado ou indo para outra direção.',array['driver_arriving','driver_arrived'],false,true,40),
  ('vehicle_mismatch','client','Veículo ou placa não conferem','Os dados não correspondem ao app.',array['driver_arriving','driver_arrived','in_progress'],true,true,50),
  ('unsafe_situation','both','Situação de segurança','Não me sinto seguro para continuar.',array['driver_arriving','driver_arrived','in_progress'],true,true,60),
  ('medical_emergency','both','Emergência médica','É necessário interromper a viagem.',array['driver_arriving','driver_arrived','in_progress'],true,true,70),
  ('client_no_show','driver','Cliente não apareceu','Aguardei no local e não encontrei o cliente.',array['driver_arrived'],false,true,10),
  ('pickup_inaccessible','driver','Não consigo acessar o local','A via ou ponto de embarque está inacessível.',array['driver_arriving','driver_arrived'],false,true,20),
  ('client_requested','driver','Cliente pediu para cancelar','O cliente solicitou o cancelamento.',array['driver_arriving','driver_arrived'],false,false,30),
  ('vehicle_issue','driver','Problema no veículo','Não é seguro continuar dirigindo.',array['driver_arriving','driver_arrived','in_progress'],true,true,40),
  ('other','both','Outro motivo','Descreva o que aconteceu.',array['searching','driver_arriving','driver_arrived'],false,true,999)
on conflict (code) do update set
  actor_role = excluded.actor_role,
  title = excluded.title,
  description = excluded.description,
  allowed_statuses = excluded.allowed_statuses,
  safety_related = excluded.safety_related,
  requires_detail = excluded.requires_detail,
  sort_order = excluded.sort_order,
  active = true;

create table if not exists public.ride_cancellations (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid references public.rides(id) on delete set null,
  ride_request_id uuid references public.ride_requests(id) on delete set null,
  actor_user_id uuid references public.profiles(id),
  actor_role text not null,
  status_at_cancel text not null,
  reason_code text references public.ride_cancellation_reasons(code),
  reason_text text,
  fee_amount numeric(12,2) not null default 0,
  fee_status text not null default 'not_applicable',
  created_at timestamptz not null default now()
);

create index if not exists idx_ride_cancellations_ride on public.ride_cancellations(ride_id, created_at desc);
create index if not exists idx_ride_cancellations_request on public.ride_cancellations(ride_request_id, created_at desc);

-- =====================================================
-- Contatos de confiança, compartilhamento e incidentes
-- =====================================================

create table if not exists public.trusted_contacts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  name text not null,
  phone text not null,
  relationship text,
  is_primary boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists uq_trusted_contact_user_phone on public.trusted_contacts(user_id, phone);

create table if not exists public.ride_share_tokens (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  owner_user_id uuid not null references public.profiles(id) on delete cascade,
  token text not null unique,
  expires_at timestamptz not null,
  revoked_at timestamptz,
  last_opened_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_ride_share_tokens_token_active on public.ride_share_tokens(token, expires_at) where revoked_at is null;

create table if not exists public.safety_incidents (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid references public.rides(id) on delete set null,
  ride_request_id uuid references public.ride_requests(id) on delete set null,
  reporter_user_id uuid not null references public.profiles(id),
  reporter_role text not null,
  incident_type text not null,
  description text not null,
  severity text not null default 'high' check (severity in ('normal','high','critical')),
  status text not null default 'open' check (status in ('open','reviewing','resolved','dismissed')),
  lat double precision,
  lng double precision,
  resolved_by uuid references public.profiles(id),
  resolved_at timestamptz,
  resolution_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_safety_incidents_status_created on public.safety_incidents(status, created_at desc);
create index if not exists idx_safety_incidents_ride_created on public.safety_incidents(ride_id, created_at desc);

-- =====================================================
-- RLS
-- =====================================================

alter table public.ride_safety_settings enable row level security;
alter table public.ride_cancellation_reasons enable row level security;
alter table public.ride_cancellations enable row level security;
alter table public.trusted_contacts enable row level security;
alter table public.ride_share_tokens enable row level security;
alter table public.safety_incidents enable row level security;

drop policy if exists safety_settings_authenticated_read on public.ride_safety_settings;
create policy safety_settings_authenticated_read on public.ride_safety_settings
for select to authenticated using (active = true or public.is_admin());

drop policy if exists safety_settings_admin_write on public.ride_safety_settings;
create policy safety_settings_admin_write on public.ride_safety_settings
for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists cancellation_reasons_authenticated_read on public.ride_cancellation_reasons;
create policy cancellation_reasons_authenticated_read on public.ride_cancellation_reasons
for select to authenticated using (active = true or public.is_admin());

drop policy if exists cancellation_reasons_admin_write on public.ride_cancellation_reasons;
create policy cancellation_reasons_admin_write on public.ride_cancellation_reasons
for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists ride_cancellations_participants_read on public.ride_cancellations;
create policy ride_cancellations_participants_read on public.ride_cancellations
for select to authenticated using (
  public.is_admin()
  or actor_user_id = auth.uid()
  or exists (
    select 1 from public.rides r
    left join public.drivers d on d.id = r.driver_id
    where r.id = ride_cancellations.ride_id
      and (r.client_id = auth.uid() or d.user_id = auth.uid())
  )
);

drop policy if exists ride_cancellations_no_direct_insert on public.ride_cancellations;
create policy ride_cancellations_no_direct_insert on public.ride_cancellations
for insert to authenticated with check (false);

drop policy if exists trusted_contacts_own_all on public.trusted_contacts;
create policy trusted_contacts_own_all on public.trusted_contacts
for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists share_tokens_owner_or_admin_read on public.ride_share_tokens;
create policy share_tokens_owner_or_admin_read on public.ride_share_tokens
for select to authenticated using (owner_user_id = auth.uid() or public.is_admin());

drop policy if exists share_tokens_no_direct_write on public.ride_share_tokens;
create policy share_tokens_no_direct_write on public.ride_share_tokens
for all to authenticated using (false) with check (false);

drop policy if exists safety_incidents_participants_read on public.safety_incidents;
create policy safety_incidents_participants_read on public.safety_incidents
for select to authenticated using (
  public.is_admin()
  or reporter_user_id = auth.uid()
  or exists (
    select 1 from public.rides r
    left join public.drivers d on d.id = r.driver_id
    where r.id = safety_incidents.ride_id
      and (r.client_id = auth.uid() or d.user_id = auth.uid())
  )
);

drop policy if exists safety_incidents_no_direct_insert on public.safety_incidents;
create policy safety_incidents_no_direct_insert on public.safety_incidents
for insert to authenticated with check (false);

-- =====================================================
-- Motivos e estimativa de cancelamento
-- =====================================================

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
  v_user_id uuid := auth.uid();
  v_driver_id uuid;
  v_role text;
  v_request public.ride_requests;
  v_ride public.rides;
  v_status text;
  v_fee numeric(12,2) := 0;
  v_settings public.ride_safety_settings;
  v_items jsonb;
begin
  if v_user_id is null then raise exception 'Usuário não autenticado.'; end if;
  select id into v_driver_id from public.drivers where user_id = v_user_id limit 1;

  if p_ride_id is not null then
    select * into v_ride from public.rides where id = p_ride_id;
    if not found then raise exception 'Corrida não encontrada.'; end if;
    p_ride_request_id := v_ride.ride_request_id;
  end if;
  select * into v_request from public.ride_requests where id = p_ride_request_id;
  if not found then raise exception 'Solicitação não encontrada.'; end if;
  if v_ride.id is null then select * into v_ride from public.rides where ride_request_id = v_request.id limit 1; end if;

  if public.is_admin() then v_role := 'admin';
  elsif v_request.client_id = v_user_id then v_role := 'client';
  elsif v_driver_id is not null and (v_request.selected_driver_id = v_driver_id or v_ride.driver_id = v_driver_id) then v_role := 'driver';
  else raise exception 'Sem permissão para esta corrida.';
  end if;

  v_status := coalesce(v_ride.status, v_request.status);
  select * into v_settings from public.ride_safety_settings where id = 1;

  if v_role = 'client' and v_status in ('accepted','driver_arriving') then
    if now() > coalesce(v_request.accepted_at, now()) + make_interval(mins => coalesce(v_settings.client_arriving_grace_minutes, 2)) then
      v_fee := coalesce(v_settings.client_arriving_fee, 5);
    end if;
  elsif v_role = 'client' and v_status = 'driver_arrived' then
    v_fee := coalesce(v_settings.client_arrived_fee, 7);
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
  where r.active = true
    and (r.actor_role = 'both' or r.actor_role = v_role)
    and v_status = any(r.allowed_statuses);

  return jsonb_build_object(
    'actor_role', v_role,
    'status', v_status,
    'estimated_fee', v_fee,
    'currency', 'BRL',
    'items', v_items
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
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_is_admin boolean := public.is_admin();
  v_role text;
  v_request public.ride_requests;
  v_ride public.rides;
  v_reason public.ride_cancellation_reasons;
  v_settings public.ride_safety_settings;
  v_status text;
  v_fee numeric(12,2) := 0;
  v_fee_status text := 'not_applicable';
  v_cancellation public.ride_cancellations;
begin
  if v_user_id is null then raise exception 'Usuário não autenticado.'; end if;
  select * into v_driver from public.drivers where user_id = v_user_id limit 1;

  if p_ride_id is not null then
    select * into v_ride from public.rides where id = p_ride_id for update;
    if not found then raise exception 'Corrida não encontrada.'; end if;
    p_ride_request_id := v_ride.ride_request_id;
  end if;

  select * into v_request from public.ride_requests where id = p_ride_request_id for update;
  if not found then raise exception 'Solicitação não encontrada.'; end if;
  if v_ride.id is null then select * into v_ride from public.rides where ride_request_id = v_request.id for update; end if;

  if v_is_admin then v_role := 'admin';
  elsif v_request.client_id = v_user_id then v_role := 'client';
  elsif v_driver.id is not null and (v_request.selected_driver_id = v_driver.id or v_ride.driver_id = v_driver.id) then v_role := 'driver';
  else raise exception 'Sem permissão para cancelar esta corrida.';
  end if;

  v_status := coalesce(v_ride.status, v_request.status);
  if v_status in ('completed','cancelled','expired') then raise exception 'Esta corrida já foi encerrada.'; end if;

  if v_role <> 'admin' then
    select * into v_reason
    from public.ride_cancellation_reasons
    where code = p_reason_code
      and active = true
      and (actor_role = 'both' or actor_role = v_role)
      and v_status = any(allowed_statuses);
    if not found then raise exception 'Selecione um motivo válido para o estado atual da corrida.'; end if;
    if v_reason.requires_detail and nullif(trim(coalesce(p_reason_text,'')), '') is null then
      raise exception 'Descreva o motivo do cancelamento.';
    end if;
    if v_status = 'in_progress' and v_reason.safety_related is not true then
      raise exception 'Uma corrida em andamento só pode ser interrompida por segurança ou emergência.';
    end if;
  else
    if nullif(trim(coalesce(p_reason_text,'')), '') is null then p_reason_text := 'Cancelada pelo administrador.'; end if;
  end if;

  select * into v_settings from public.ride_safety_settings where id = 1;
  if v_role = 'client' and v_status in ('accepted','driver_arriving') then
    if now() > coalesce(v_request.accepted_at, now()) + make_interval(mins => coalesce(v_settings.client_arriving_grace_minutes, 2)) then
      v_fee := coalesce(v_settings.client_arriving_fee, 5);
    end if;
  elsif v_role = 'client' and v_status = 'driver_arrived' then
    v_fee := coalesce(v_settings.client_arrived_fee, 7);
  end if;
  if v_fee > 0 then v_fee_status := 'pending'; end if;

  update public.ride_requests
     set status = 'cancelled', cancelled_at = now(), cancel_reason = coalesce(nullif(trim(p_reason_text),''), v_reason.title, 'Cancelada'),
         cancelled_by_user_id = v_user_id, cancellation_actor_role = v_role,
         cancellation_reason_code = p_reason_code, cancellation_fee = v_fee,
         cancellation_fee_status = v_fee_status, state_version = state_version + 1, updated_at = now()
   where id = v_request.id returning * into v_request;

  update public.ride_offers
     set status = 'expired', responded_at = coalesce(responded_at, now())
   where ride_request_id = v_request.id and status = 'pending';

  if v_ride.id is not null then
    update public.rides
       set status = 'cancelled', cancel_reason = coalesce(nullif(trim(p_reason_text),''), v_reason.title, 'Cancelada'),
           cancelled_by_user_id = v_user_id, cancellation_actor_role = v_role,
           cancellation_reason_code = p_reason_code, cancellation_fee = v_fee,
           cancellation_fee_status = v_fee_status,
           safety_status = case when coalesce(v_reason.safety_related,false) then 'incident_reported' else safety_status end,
           emergency_active = case when coalesce(v_reason.safety_related,false) then true else emergency_active end,
           last_status_at = now(), state_version = state_version + 1, updated_at = now()
     where id = v_ride.id returning * into v_ride;
  end if;

  insert into public.ride_cancellations(ride_id, ride_request_id, actor_user_id, actor_role, status_at_cancel, reason_code, reason_text, fee_amount, fee_status)
  values (v_ride.id, v_request.id, v_user_id, v_role, v_status, p_reason_code, nullif(trim(p_reason_text),''), v_fee, v_fee_status)
  returning * into v_cancellation;

  if v_ride.id is not null then
    insert into public.ride_status_events(ride_id, ride_request_id, actor_user_id, actor_role, previous_status, new_status, metadata)
    values (v_ride.id, v_request.id, v_user_id, v_role, v_status, 'cancellation_details', jsonb_build_object(
      'reason_code', p_reason_code, 'reason_text', p_reason_text, 'fee_amount', v_fee, 'fee_status', v_fee_status
    ));
  end if;

  if v_role = 'driver' and v_driver.id is not null then
    update public.drivers set is_online = false, updated_at = now() where id = v_driver.id;
  elsif v_role in ('client','admin') and v_ride.driver_id is not null and v_status <> 'in_progress' then
    update public.drivers set is_online = true, updated_at = now() where id = v_ride.driver_id;
  end if;

  return jsonb_build_object('ride_request', to_jsonb(v_request), 'ride', to_jsonb(v_ride), 'cancellation', to_jsonb(v_cancellation));
end;
$$;

-- Mantém compatibilidade com chamadas antigas, mas passa pela nova validação.
create or replace function public.cancel_ride_rpc(
  p_ride_request_id uuid default null,
  p_ride_id uuid default null,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  return public.cancel_ride_secure_rpc(
    p_ride_request_id,
    p_ride_id,
    'other',
    coalesce(nullif(trim(p_reason),''), 'Cancelamento solicitado no aplicativo')
  );
end;
$$;

-- =====================================================
-- Contatos de confiança
-- =====================================================

create or replace function public.list_trusted_contacts_rpc()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_items jsonb;
begin
  if auth.uid() is null then raise exception 'Usuário não autenticado.'; end if;
  select coalesce(jsonb_agg(to_jsonb(c) order by c.is_primary desc, c.name), '[]'::jsonb)
  into v_items from public.trusted_contacts c where c.user_id = auth.uid();
  return jsonb_build_object('items', v_items);
end; $$;

create or replace function public.upsert_trusted_contact_rpc(
  p_id uuid default null,
  p_name text default null,
  p_phone text default null,
  p_relationship text default null,
  p_is_primary boolean default false
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_contact public.trusted_contacts;
begin
  if auth.uid() is null then raise exception 'Usuário não autenticado.'; end if;
  if nullif(trim(coalesce(p_name,'')), '') is null then raise exception 'Informe o nome.'; end if;
  if nullif(trim(coalesce(p_phone,'')), '') is null then raise exception 'Informe o telefone.'; end if;
  if p_is_primary then update public.trusted_contacts set is_primary = false, updated_at = now() where user_id = auth.uid(); end if;

  if p_id is null then
    insert into public.trusted_contacts(user_id,name,phone,relationship,is_primary)
    values(auth.uid(),trim(p_name),trim(p_phone),nullif(trim(p_relationship),''),coalesce(p_is_primary,false))
    returning * into v_contact;
  else
    update public.trusted_contacts set name=trim(p_name), phone=trim(p_phone), relationship=nullif(trim(p_relationship),''),
      is_primary=coalesce(p_is_primary,false), updated_at=now()
    where id=p_id and user_id=auth.uid() returning * into v_contact;
    if not found then raise exception 'Contato não encontrado.'; end if;
  end if;
  return jsonb_build_object('contact',to_jsonb(v_contact));
end; $$;

create or replace function public.delete_trusted_contact_rpc(p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_deleted integer;
begin
  delete from public.trusted_contacts where id=p_id and user_id=auth.uid();
  get diagnostics v_deleted = row_count;
  return jsonb_build_object('deleted',v_deleted > 0);
end; $$;

-- =====================================================
-- Compartilhamento seguro da viagem
-- =====================================================

create or replace function public.create_ride_share_token_rpc(p_ride_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ride public.rides; v_driver_id uuid; v_hours integer := 24; v_token public.ride_share_tokens;
begin
  if auth.uid() is null then raise exception 'Usuário não autenticado.'; end if;
  select id into v_driver_id from public.drivers where user_id=auth.uid() limit 1;
  select * into v_ride from public.rides where id=p_ride_id;
  if not found then raise exception 'Corrida não encontrada.'; end if;
  if not (v_ride.client_id=auth.uid() or v_ride.driver_id=v_driver_id) then raise exception 'Sem permissão para compartilhar esta viagem.'; end if;
  if v_ride.status not in ('driver_arriving','driver_arrived','in_progress') then raise exception 'A viagem não está disponível para compartilhamento.'; end if;
  select share_token_hours into v_hours from public.ride_safety_settings where id=1;
  update public.ride_share_tokens set revoked_at=now() where ride_id=p_ride_id and owner_user_id=auth.uid() and revoked_at is null;
  insert into public.ride_share_tokens(ride_id,owner_user_id,token,expires_at)
  values(
    p_ride_id,
    auth.uid(),
    replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''),
    now()+make_interval(hours=>coalesce(v_hours,24))
  )
  returning * into v_token;
  return jsonb_build_object('share',to_jsonb(v_token));
end; $$;

create or replace function public.revoke_ride_share_token_rpc(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_count integer;
begin
  update public.ride_share_tokens set revoked_at=now() where token=p_token and owner_user_id=auth.uid() and revoked_at is null;
  get diagnostics v_count=row_count;
  return jsonb_build_object('revoked',v_count>0);
end; $$;

create or replace function public.get_shared_ride_rpc(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_share public.ride_share_tokens; v_ride public.rides; v_driver public.drivers; v_profile public.profiles; v_vehicle public.vehicles;
  v_lat double precision; v_lng double precision; v_location_at timestamptz;
begin
  select * into v_share from public.ride_share_tokens
  where token=p_token and revoked_at is null and expires_at>now();
  if not found then raise exception 'Link inválido ou expirado.'; end if;
  update public.ride_share_tokens set last_opened_at=now() where id=v_share.id;
  select * into v_ride from public.rides where id=v_share.ride_id;
  if not found then raise exception 'Viagem não encontrada.'; end if;
  select * into v_driver from public.drivers where id=v_ride.driver_id;
  select * into v_profile from public.profiles where id=v_driver.user_id;
  select * into v_vehicle from public.vehicles where id=v_ride.vehicle_id;
  select lat,lng,created_at into v_lat,v_lng,v_location_at from public.ride_locations where ride_id=v_ride.id order by created_at desc limit 1;
  return jsonb_build_object(
    'ride',jsonb_build_object('id',v_ride.id,'status',v_ride.status,'pickup_address',v_ride.pickup_address,'destination_address',v_ride.destination_address,
      'pickup_lat',v_ride.pickup_lat,'pickup_lng',v_ride.pickup_lng,'destination_lat',v_ride.destination_lat,'destination_lng',v_ride.destination_lng,
      'started_at',v_ride.started_at,'created_at',v_ride.created_at),
    'driver',jsonb_build_object('name',split_part(coalesce(v_profile.name,'Motorista'),' ',1),'rating',v_driver.rating),
    'vehicle',jsonb_build_object('brand',v_vehicle.brand,'model',v_vehicle.model,'color',v_vehicle.color,
      'plate',case when length(coalesce(v_vehicle.plate,''))>=4 then '***'||right(v_vehicle.plate,4) else v_vehicle.plate end,
      'vehicle_type',coalesce(v_vehicle.vehicle_type,'car')),
    'location',case when v_lat is null then null else jsonb_build_object('lat',v_lat,'lng',v_lng,'created_at',v_location_at) end,
    'expires_at',v_share.expires_at
  );
end; $$;

-- =====================================================
-- Incidente, SOS visual e auditoria
-- =====================================================

create or replace function public.create_safety_incident_rpc(
  p_ride_id uuid,
  p_incident_type text,
  p_description text,
  p_severity text default 'high',
  p_lat double precision default null,
  p_lng double precision default null
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ride public.rides; v_driver_id uuid; v_role text; v_incident public.safety_incidents; v_ticket public.support_tickets;
begin
  if auth.uid() is null then raise exception 'Usuário não autenticado.'; end if;
  select id into v_driver_id from public.drivers where user_id=auth.uid() limit 1;
  select * into v_ride from public.rides where id=p_ride_id for update;
  if not found then raise exception 'Corrida não encontrada.'; end if;
  if v_ride.client_id=auth.uid() then v_role:='client';
  elsif v_ride.driver_id=v_driver_id then v_role:='driver';
  elsif public.is_admin() then v_role:='admin';
  else raise exception 'Sem permissão para registrar incidente.'; end if;
  if nullif(trim(coalesce(p_description,'')),'') is null then raise exception 'Descreva o ocorrido.'; end if;

  insert into public.safety_incidents(ride_id,ride_request_id,reporter_user_id,reporter_role,incident_type,description,severity,lat,lng)
  values(v_ride.id,v_ride.ride_request_id,auth.uid(),v_role,coalesce(nullif(trim(p_incident_type),''),'other'),trim(p_description),
    case when p_severity in ('normal','high','critical') then p_severity else 'high' end,p_lat,p_lng)
  returning * into v_incident;

  update public.rides set emergency_active=(p_severity='critical'), safety_status='incident_reported', updated_at=now() where id=v_ride.id returning * into v_ride;

  insert into public.support_tickets(user_id,ride_id,subject,message,status,category,priority)
  values(auth.uid(),v_ride.id,'Incidente de segurança - '||coalesce(p_incident_type,'outro'),trim(p_description),'open','safety',
    case when p_severity='critical' then 'urgent' else 'high' end)
  returning * into v_ticket;

  insert into public.ride_status_events(ride_id,ride_request_id,actor_user_id,actor_role,previous_status,new_status,metadata)
  values(v_ride.id,v_ride.ride_request_id,auth.uid(),v_role,v_ride.status,'safety_incident',jsonb_build_object('incident_id',v_incident.id,'type',p_incident_type,'severity',p_severity));

  return jsonb_build_object('incident',to_jsonb(v_incident),'ticket',to_jsonb(v_ticket),'ride',to_jsonb(v_ride));
end; $$;

create or replace function public.list_my_safety_incidents_rpc(p_ride_id uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_driver_id uuid; v_items jsonb;
begin
  select id into v_driver_id from public.drivers where user_id=auth.uid() limit 1;
  select coalesce(jsonb_agg(to_jsonb(i) order by i.created_at desc),'[]'::jsonb) into v_items
  from public.safety_incidents i
  left join public.rides r on r.id=i.ride_id
  where (i.reporter_user_id=auth.uid() or r.client_id=auth.uid() or r.driver_id=v_driver_id or public.is_admin())
    and (p_ride_id is null or i.ride_id=p_ride_id);
  return jsonb_build_object('items',v_items);
end; $$;

create or replace function public.admin_resolve_safety_incident_rpc(p_incident_id uuid,p_status text,p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_incident public.safety_incidents;
begin
  if not public.is_admin() then raise exception 'Apenas administradores.'; end if;
  if p_status not in ('reviewing','resolved','dismissed') then raise exception 'Status inválido.'; end if;
  update public.safety_incidents set status=p_status,resolution_note=nullif(trim(p_note),''),resolved_by=case when p_status in ('resolved','dismissed') then auth.uid() else resolved_by end,
    resolved_at=case when p_status in ('resolved','dismissed') then now() else null end,updated_at=now()
  where id=p_incident_id returning * into v_incident;
  if not found then raise exception 'Incidente não encontrado.'; end if;
  if p_status in ('resolved','dismissed') and v_incident.ride_id is not null then
    update public.rides set emergency_active=false,safety_status='resolved',updated_at=now() where id=v_incident.ride_id;
  end if;
  return jsonb_build_object('incident',to_jsonb(v_incident));
end; $$;

drop function if exists public.admin_cancel_ride_secure_rpc(uuid,text);
create or replace function public.admin_cancel_ride_secure_rpc(p_ride_id uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Apenas administradores.'; end if;
  return public.cancel_ride_secure_rpc(null,p_ride_id,null,coalesce(nullif(trim(p_reason),''),'Intervenção administrativa'));
end; $$;

create or replace function public.admin_safety_overview_rpc()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_incidents jsonb; v_cancellations jsonb;
begin
  if not public.is_admin() then raise exception 'Apenas administradores.'; end if;
  select coalesce(jsonb_agg(to_jsonb(i) order by i.created_at desc),'[]'::jsonb) into v_incidents
  from (select * from public.safety_incidents where status in ('open','reviewing') order by created_at desc limit 50) i;
  select coalesce(jsonb_agg(to_jsonb(c) order by c.created_at desc),'[]'::jsonb) into v_cancellations
  from (select * from public.ride_cancellations order by created_at desc limit 50) c;
  return jsonb_build_object('incidents',v_incidents,'cancellations',v_cancellations);
end; $$;

-- Realtime
DO $$ begin
  begin alter publication supabase_realtime add table public.safety_incidents; exception when duplicate_object then null; when undefined_object then null; end;
  begin alter publication supabase_realtime add table public.ride_cancellations; exception when duplicate_object then null; when undefined_object then null; end;
end $$;

-- Grants
grant execute on function public.get_cancel_options_rpc(uuid,uuid) to authenticated;
grant execute on function public.cancel_ride_secure_rpc(uuid,uuid,text,text) to authenticated;
grant execute on function public.cancel_ride_rpc(uuid,uuid,text) to authenticated;
grant execute on function public.list_trusted_contacts_rpc() to authenticated;
grant execute on function public.upsert_trusted_contact_rpc(uuid,text,text,text,boolean) to authenticated;
grant execute on function public.delete_trusted_contact_rpc(uuid) to authenticated;
grant execute on function public.create_ride_share_token_rpc(uuid) to authenticated;
grant execute on function public.revoke_ride_share_token_rpc(text) to authenticated;
grant execute on function public.get_shared_ride_rpc(text) to anon, authenticated;
grant execute on function public.create_safety_incident_rpc(uuid,text,text,text,double precision,double precision) to authenticated;
grant execute on function public.list_my_safety_incidents_rpc(uuid) to authenticated;
grant execute on function public.admin_resolve_safety_incident_rpc(uuid,text,text) to authenticated;
grant execute on function public.admin_cancel_ride_secure_rpc(uuid,text) to authenticated;
grant execute on function public.admin_safety_overview_rpc() to authenticated;

notify pgrst, 'reload schema';
