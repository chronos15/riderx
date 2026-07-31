-- RiderX / Uber Project - Etapa 8
-- Painel administrativo completo: operação, aprovação, tarifas, regiões, suporte e auditoria.

create extension if not exists pgcrypto;
create extension if not exists postgis;

alter table public.drivers
  add column if not exists rejection_reason text;

alter table public.fare_category_settings
  add column if not exists base_fare numeric(12,2) not null default 0,
  add column if not exists price_per_km numeric(12,2) not null default 0,
  add column if not exists price_per_minute numeric(12,2) not null default 0,
  add column if not exists minimum_fare numeric(12,2) not null default 0;

alter table public.support_tickets
  add column if not exists resolution text,
  add column if not exists resolved_by uuid references public.profiles(id),
  add column if not exists resolved_at timestamptz;

insert into public.vehicle_categories (code, name, description, icon, sort_order, active)
values ('x_moto', 'Moto', 'Viagens rápidas e econômicas em motocicleta.', 'two_wheeler', 0, true)
on conflict (code) do update set
  name = excluded.name,
  description = excluded.description,
  icon = excluded.icon,
  sort_order = excluded.sort_order,
  active = excluded.active,
  updated_at = now();

insert into public.fare_category_settings as fcs (
  category_code, rate_multiplier, minimum_multiplier,
  base_fare, price_per_km, price_per_minute, minimum_fare, active
)
values
  ('x_moto', .68, .68, 2.50, 1.20, .18, 5.00, true),
  ('x_compact', 1.00, 1.00, 5.00, 2.00, .30, 8.00, true),
  ('x_comfort', 1.28, 1.20, 6.50, 2.60, .38, 10.00, true),
  ('x_premium', 1.65, 1.45, 9.00, 3.40, .50, 15.00, true),
  ('x_xl', 1.95, 1.70, 11.00, 4.00, .58, 18.00, true)
on conflict (category_code) do update set
  base_fare = case when fcs.base_fare = 0 then excluded.base_fare else fcs.base_fare end,
  price_per_km = case when fcs.price_per_km = 0 then excluded.price_per_km else fcs.price_per_km end,
  price_per_minute = case when fcs.price_per_minute = 0 then excluded.price_per_minute else fcs.price_per_minute end,
  minimum_fare = case when fcs.minimum_fare = 0 then excluded.minimum_fare else fcs.minimum_fare end,
  updated_at = now();

create table if not exists public.platform_operation_settings (
  id smallint primary key default 1 check (id = 1),
  search_radius_km numeric(8,2) not null default 5,
  search_radius_step_km numeric(8,2) not null default 5,
  max_search_radius_km numeric(8,2) not null default 30,
  offer_timeout_seconds integer not null default 15 check (offer_timeout_seconds between 5 and 120),
  search_timeout_minutes integer not null default 5 check (search_timeout_minutes between 1 and 30),
  location_update_seconds integer not null default 5 check (location_update_seconds between 3 and 60),
  platform_fee_percent numeric(5,2) not null default 20,
  cancellation_fee numeric(12,2) not null default 5,
  support_phone text,
  emergency_phone text default '190',
  allow_test_mode boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

insert into public.platform_operation_settings (id)
values (1)
on conflict (id) do nothing;

create table if not exists public.service_regions (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  city text not null,
  state text,
  active boolean not null default true,
  base_multiplier numeric(8,2) not null default 1,
  geojson jsonb,
  area geography(MultiPolygon, 4326),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_service_regions_active on public.service_regions(active);
create index if not exists idx_service_regions_area on public.service_regions using gist(area);

create or replace function public.sync_service_region_area()
returns trigger
language plpgsql
set search_path = public, extensions
as $$
begin
  if new.geojson is null then
    new.area := null;
  else
    begin
      new.area := st_multi(st_setsrid(st_geomfromgeojson(new.geojson::text), 4326))::geography;
    exception when others then
      raise exception 'GeoJSON inválido para a região: %', sqlerrm;
    end;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists trg_service_region_area on public.service_regions;
create trigger trg_service_region_area
before insert or update of geojson, name, city, state, active, base_multiplier
on public.service_regions
for each row execute function public.sync_service_region_area();

alter table public.platform_operation_settings enable row level security;
alter table public.service_regions enable row level security;

drop policy if exists platform_settings_read_authenticated on public.platform_operation_settings;
create policy platform_settings_read_authenticated
on public.platform_operation_settings for select
to authenticated using (true);

drop policy if exists platform_settings_admin_write on public.platform_operation_settings;
create policy platform_settings_admin_write
on public.platform_operation_settings for all
to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists service_regions_read_active_or_admin on public.service_regions;
create policy service_regions_read_active_or_admin
on public.service_regions for select
to authenticated using (active = true or public.is_admin());

drop policy if exists service_regions_admin_write on public.service_regions;
create policy service_regions_admin_write
on public.service_regions for all
to authenticated using (public.is_admin()) with check (public.is_admin());

-- =====================================================
-- Dashboard administrativo
-- =====================================================
create or replace function public.admin_dashboard_v2_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_today timestamptz := date_trunc('day', now());
  v_result jsonb;
begin
  if not public.is_admin() then
    raise exception 'Apenas administradores.';
  end if;

  select jsonb_build_object(
    'clients', (select count(*) from public.profiles where role = 'client'),
    'active_clients', (select count(*) from public.profiles where role = 'client' and status = 'active'),
    'drivers', (select count(*) from public.drivers),
    'online_drivers', (select count(*) from public.drivers where is_online = true),
    'pending_drivers', (select count(*) from public.drivers where approval_status = 'pending'),
    'rides_today', (select count(*) from public.rides where created_at >= v_today),
    'active_rides', (select count(*) from public.rides where status in ('accepted','driver_arriving','driver_arrived','in_progress')),
    'completed_today', (select count(*) from public.rides where status = 'completed' and coalesce(finished_at,created_at) >= v_today),
    'cancelled_today', (select count(*) from public.rides where status = 'cancelled' and updated_at >= v_today),
    'gmv_today', coalesce((select sum(final_price) from public.rides where status = 'completed' and coalesce(finished_at,created_at) >= v_today),0),
    'platform_fee_today', coalesce((select sum(platform_fee) from public.rides where status = 'completed' and coalesce(finished_at,created_at) >= v_today),0),
    'open_tickets', (select count(*) from public.support_tickets where status in ('open','reviewing')),
    'open_incidents', (select count(*) from public.safety_incidents where status not in ('resolved','dismissed')),
    'avg_rating', coalesce((select avg(rating) from public.ratings),0)
  ) into v_result;

  return v_result;
end;
$$;

grant execute on function public.admin_dashboard_v2_rpc() to authenticated;

-- =====================================================
-- Lista de motoristas agregada
-- =====================================================
create or replace function public.admin_list_drivers_rpc(
  p_search text default '',
  p_status text default 'all'
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_result jsonb;
begin
  if not public.is_admin() then raise exception 'Apenas administradores.'; end if;

  select coalesce(jsonb_agg(item order by item->>'name'), '[]'::jsonb)
  into v_result
  from (
    select jsonb_build_object(
      'id', d.id,
      'user_id', d.user_id,
      'name', coalesce(p.name,'Sem nome'),
      'phone', coalesce(p.phone,''),
      'avatar_url', p.avatar_url,
      'profile_status', p.status,
      'approval_status', d.approval_status,
      'rejection_reason', d.rejection_reason,
      'is_online', d.is_online,
      'rating', d.rating,
      'total_trips', d.total_trips,
      'last_location_at', d.last_location_at,
      'current_lat', d.current_lat,
      'current_lng', d.current_lng,
      'vehicles', coalesce((select jsonb_agg(to_jsonb(v) order by v.is_primary desc, v.created_at desc) from public.vehicles v where v.driver_id=d.id),'[]'::jsonb),
      'documents', coalesce((select jsonb_agg(to_jsonb(dd) order by dd.created_at desc) from public.driver_documents dd where dd.driver_id=d.id),'[]'::jsonb),
      'primary_vehicle', (select to_jsonb(v) from public.vehicles v where v.driver_id=d.id order by v.is_primary desc, v.created_at desc limit 1),
      'pending_documents', (select count(*) from public.driver_documents dd where dd.driver_id=d.id and dd.status='pending')
    ) as item
    from public.drivers d
    join public.profiles p on p.id=d.user_id
    where (p_status='all' or d.approval_status=p_status)
      and (
        coalesce(trim(p_search),'')=''
        or lower(coalesce(p.name,'')) like '%'||lower(trim(p_search))||'%'
        or lower(coalesce(p.phone,'')) like '%'||lower(trim(p_search))||'%'
        or exists(select 1 from public.vehicles vx where vx.driver_id=d.id and lower(coalesce(vx.plate,'')) like '%'||lower(trim(p_search))||'%')
      )
  ) q;
  return v_result;
end;
$$;

grant execute on function public.admin_list_drivers_rpc(text,text) to authenticated;

create or replace function public.admin_list_clients_rpc(
  p_search text default '',
  p_status text default 'all'
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_result jsonb;
begin
  if not public.is_admin() then raise exception 'Apenas administradores.'; end if;
  select coalesce(jsonb_agg(item order by item->>'created_at' desc),'[]'::jsonb)
  into v_result
  from (
    select jsonb_build_object(
      'id', p.id,
      'name', coalesce(p.name,'Sem nome'),
      'phone', coalesce(p.phone,''),
      'status', p.status,
      'created_at', p.created_at,
      'ride_count', (select count(*) from public.rides r where r.client_id=p.id),
      'total_spent', coalesce((select sum(r.final_price) from public.rides r where r.client_id=p.id and r.status='completed'),0),
      'last_ride_at', (select max(r.created_at) from public.rides r where r.client_id=p.id)
    ) item
    from public.profiles p
    where p.role='client'
      and (p_status='all' or p.status=p_status)
      and (coalesce(trim(p_search),'')='' or lower(coalesce(p.name,'')) like '%'||lower(trim(p_search))||'%' or lower(coalesce(p.phone,'')) like '%'||lower(trim(p_search))||'%')
  ) q;
  return v_result;
end;
$$;

grant execute on function public.admin_list_clients_rpc(text,text) to authenticated;

-- =====================================================
-- Aprovação, bloqueios e atendimento
-- =====================================================
create or replace function public.admin_review_driver_rpc(
  p_driver_id uuid,
  p_status text,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_admin uuid := auth.uid();
begin
  if not public.is_admin() then raise exception 'Apenas administradores.'; end if;
  if p_status not in ('pending','approved','rejected') then raise exception 'Status inválido.'; end if;
  if p_status='rejected' and coalesce(trim(p_reason),'')='' then raise exception 'Informe o motivo da reprovação.'; end if;

  update public.drivers
  set approval_status=p_status,
      rejection_reason=case when p_status='rejected' then p_reason else null end,
      is_online=case when p_status='approved' then is_online else false end,
      updated_at=now()
  where id=p_driver_id
  returning * into v_driver;
  if v_driver.id is null then raise exception 'Motorista não encontrado.'; end if;

  insert into public.admin_logs(admin_id,action,entity,entity_id,metadata)
  values(v_admin,'driver_review','drivers',p_driver_id,jsonb_build_object('status',p_status,'reason',p_reason));

  return to_jsonb(v_driver);
end;
$$;

grant execute on function public.admin_review_driver_rpc(uuid,text,text) to authenticated;

create or replace function public.admin_set_user_status_rpc(
  p_user_id uuid,
  p_status text,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_profile public.profiles;
begin
  if not public.is_admin() then raise exception 'Apenas administradores.'; end if;
  if p_status not in ('active','blocked') then raise exception 'Status inválido.'; end if;
  update public.profiles set status=p_status, updated_at=now() where id=p_user_id returning * into v_profile;
  if v_profile.id is null then raise exception 'Usuário não encontrado.'; end if;
  if p_status='blocked' then update public.drivers set is_online=false,updated_at=now() where user_id=p_user_id; end if;
  insert into public.admin_logs(admin_id,action,entity,entity_id,metadata)
  values(auth.uid(),'user_status_changed','profiles',p_user_id,jsonb_build_object('status',p_status,'reason',p_reason));
  return to_jsonb(v_profile);
end;
$$;

grant execute on function public.admin_set_user_status_rpc(uuid,text,text) to authenticated;

create or replace function public.admin_get_ride_detail_rpc(p_ride_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ride jsonb;
begin
  if not public.is_admin() then raise exception 'Apenas administradores.'; end if;
  select to_jsonb(r)
    || jsonb_build_object(
      'client',(select to_jsonb(p) from public.profiles p where p.id=r.client_id),
      'driver',(select to_jsonb(d)||jsonb_build_object('profiles',(select to_jsonb(p) from public.profiles p where p.id=d.user_id)) from public.drivers d where d.id=r.driver_id),
      'vehicle',(select to_jsonb(v) from public.vehicles v where v.id=r.vehicle_id)
    ) into v_ride
  from public.rides r where r.id=p_ride_id;
  if v_ride is null then raise exception 'Corrida não encontrada.'; end if;
  return jsonb_build_object(
    'ride',v_ride,
    'locations',coalesce((select jsonb_agg(to_jsonb(l) order by l.created_at) from (select * from public.ride_locations where ride_id=p_ride_id order by created_at desc limit 1000) l),'[]'::jsonb),
    'events',coalesce((select jsonb_agg(to_jsonb(e) order by e.created_at) from public.ride_status_events e where e.ride_id=p_ride_id),'[]'::jsonb),
    'cancellations',coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at) from public.ride_cancellations c where c.ride_id=p_ride_id),'[]'::jsonb),
    'incidents',coalesce((select jsonb_agg(to_jsonb(i) order by i.created_at) from public.safety_incidents i where i.ride_id=p_ride_id),'[]'::jsonb)
  );
end;
$$;

grant execute on function public.admin_get_ride_detail_rpc(uuid) to authenticated;

create or replace function public.admin_update_ticket_rpc(
  p_ticket_id uuid,
  p_status text,
  p_resolution text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ticket public.support_tickets;
begin
  if not public.is_admin() then raise exception 'Apenas administradores.'; end if;
  if p_status not in ('open','reviewing','resolved','closed') then raise exception 'Status inválido.'; end if;
  update public.support_tickets
  set status=p_status,
      resolution=coalesce(p_resolution,resolution),
      resolved_by=case when p_status in ('resolved','closed') then auth.uid() else resolved_by end,
      resolved_at=case when p_status in ('resolved','closed') then now() else null end,
      updated_at=now()
  where id=p_ticket_id returning * into v_ticket;
  if v_ticket.id is null then raise exception 'Chamado não encontrado.'; end if;
  insert into public.admin_logs(admin_id,action,entity,entity_id,metadata)
  values(auth.uid(),'support_ticket_updated','support_tickets',p_ticket_id,jsonb_build_object('status',p_status,'resolution',p_resolution));
  return to_jsonb(v_ticket);
end;
$$;

grant execute on function public.admin_update_ticket_rpc(uuid,text,text) to authenticated;

-- Realtime para as telas administrativas.
do $$
begin
  begin alter publication supabase_realtime add table public.platform_operation_settings; exception when duplicate_object then null; when undefined_object then null; end;
  begin alter publication supabase_realtime add table public.service_regions; exception when duplicate_object then null; when undefined_object then null; end;
end $$;

notify pgrst, 'reload schema';
