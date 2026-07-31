-- Etapa 6.13.1
-- Marcador preso à rota + frota online visível ao cliente antes do aceite.

alter table public.drivers
  add column if not exists current_bearing double precision not null default 0;

create table if not exists public.driver_public_locations (
  driver_id uuid primary key references public.drivers(id) on delete cascade,
  lat double precision not null,
  lng double precision not null,
  bearing double precision not null default 0,
  vehicle_type text not null default 'car' check (vehicle_type in ('car', 'moto')),
  is_online boolean not null default false,
  last_location_at timestamptz,
  updated_at timestamptz not null default now()
);

create index if not exists idx_driver_public_locations_online_type
  on public.driver_public_locations(is_online, vehicle_type, last_location_at desc);

alter table public.driver_public_locations enable row level security;

drop policy if exists "driver_public_locations_select_authenticated" on public.driver_public_locations;
create policy "driver_public_locations_select_authenticated"
on public.driver_public_locations for select
to authenticated
using (
  is_online = true
  and last_location_at is not null
  and last_location_at > now() - interval '15 minutes'
);

-- Apenas backend/trigger escreve nessa tabela pública reduzida.
revoke insert, update, delete on public.driver_public_locations from authenticated;
grant select on public.driver_public_locations to authenticated;

create or replace function public.resolve_driver_vehicle_type(p_driver_id uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (
      select case when lower(coalesce(v.vehicle_type, 'car')) = 'moto' then 'moto' else 'car' end
      from public.vehicles v
      where v.driver_id = p_driver_id
      order by coalesce(v.is_primary, false) desc,
               case when lower(coalesce(v.status, '')) in ('approved', 'active') then 0 else 1 end,
               v.updated_at desc
      limit 1
    ),
    'car'
  );
$$;

create or replace function public.sync_driver_public_location()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.current_lat is null or new.current_lng is null then
    delete from public.driver_public_locations where driver_id = new.id;
    return new;
  end if;

  insert into public.driver_public_locations (
    driver_id, lat, lng, bearing, vehicle_type, is_online, last_location_at, updated_at
  ) values (
    new.id,
    new.current_lat,
    new.current_lng,
    coalesce(new.current_bearing, 0),
    public.resolve_driver_vehicle_type(new.id),
    new.is_online,
    new.last_location_at,
    now()
  )
  on conflict (driver_id) do update set
    lat = excluded.lat,
    lng = excluded.lng,
    bearing = excluded.bearing,
    vehicle_type = excluded.vehicle_type,
    is_online = excluded.is_online,
    last_location_at = excluded.last_location_at,
    updated_at = now();

  return new;
end;
$$;

drop trigger if exists trg_sync_driver_public_location on public.drivers;
create trigger trg_sync_driver_public_location
after insert or update of current_lat, current_lng, current_bearing, is_online, last_location_at
on public.drivers
for each row execute function public.sync_driver_public_location();

create or replace function public.sync_vehicle_type_public_location()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver_id uuid;
begin
  if tg_op = 'DELETE' then
    v_driver_id := old.driver_id;
  else
    v_driver_id := new.driver_id;
  end if;
  update public.driver_public_locations
     set vehicle_type = public.resolve_driver_vehicle_type(v_driver_id),
         updated_at = now()
   where driver_id = v_driver_id;
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_sync_vehicle_type_public_location on public.vehicles;
create trigger trg_sync_vehicle_type_public_location
after insert or update or delete
on public.vehicles
for each row execute function public.sync_vehicle_type_public_location();

-- Preenche a tabela reduzida para motoristas já existentes.
insert into public.driver_public_locations (
  driver_id, lat, lng, bearing, vehicle_type, is_online, last_location_at, updated_at
)
select
  d.id,
  d.current_lat,
  d.current_lng,
  coalesce(d.current_bearing, 0),
  public.resolve_driver_vehicle_type(d.id),
  d.is_online,
  d.last_location_at,
  now()
from public.drivers d
where d.current_lat is not null and d.current_lng is not null
on conflict (driver_id) do update set
  lat = excluded.lat,
  lng = excluded.lng,
  bearing = excluded.bearing,
  vehicle_type = excluded.vehicle_type,
  is_online = excluded.is_online,
  last_location_at = excluded.last_location_at,
  updated_at = now();

-- Substitui a RPC anterior para incluir bearing sem quebrar chamadas antigas.
drop function if exists public.update_driver_location_rpc(double precision, double precision);
drop function if exists public.update_driver_location_rpc(double precision, double precision, double precision);

create or replace function public.update_driver_location_rpc(
  p_lat double precision,
  p_lng double precision,
  p_bearing double precision default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_location geography(Point, 4326);
  v_ride public.rides;
  v_refresh jsonb := null;
begin
  if v_user_id is null then raise exception 'Usuário não autenticado.'; end if;

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  limit 1;

  if not found or v_driver.approval_status <> 'approved' then
    raise exception 'Motorista não aprovado.';
  end if;

  v_location := st_setsrid(st_makepoint(p_lng, p_lat), 4326)::geography;

  update public.drivers
     set current_lat = p_lat,
         current_lng = p_lng,
         current_bearing = coalesce(p_bearing, current_bearing, 0),
         current_location = v_location,
         last_location_at = now(),
         updated_at = now()
   where id = v_driver.id
   returning * into v_driver;

  select * into v_ride
  from public.rides
  where driver_id = v_driver.id
    and status in ('accepted','driver_arriving','driver_arrived','in_progress')
  order by created_at desc
  limit 1;

  if found then
    insert into public.ride_locations (ride_id, driver_id, lat, lng, location)
    values (v_ride.id, v_driver.id, p_lat, p_lng, v_location);
  elsif v_driver.is_online is true then
    v_refresh := public.refresh_driver_available_offers_rpc();
  end if;

  return jsonb_build_object(
    'driver', to_jsonb(v_driver),
    'active_ride', case when v_ride.id is null then null else to_jsonb(v_ride) - 'boarding_code' end,
    'matching', v_refresh
  );
end;
$$;

grant execute on function public.update_driver_location_rpc(double precision, double precision, double precision) to authenticated;

-- Realtime da frota pública reduzida.
do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'driver_public_locations'
  ) then
    alter publication supabase_realtime add table public.driver_public_locations;
  end if;
end $$;

notify pgrst, 'reload schema';
