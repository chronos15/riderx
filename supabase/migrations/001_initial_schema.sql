-- Uber Clone MVP - Etapa 1
-- Supabase/PostgreSQL schema, PostGIS, RLS e RPCs iniciais.

create extension if not exists "uuid-ossp";
create extension if not exists postgis;

-- =====================================================
-- Helpers
-- =====================================================

create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- =====================================================
-- Core tables
-- =====================================================

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text,
  phone text,
  avatar_url text,
  role text not null default 'client' check (role in ('client', 'driver', 'admin')),
  status text not null default 'active' check (status in ('active', 'blocked', 'pending')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.drivers (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid not null unique references public.profiles(id) on delete cascade,
  document_number text,
  birth_date date,
  approval_status text not null default 'pending' check (approval_status in ('pending', 'approved', 'rejected')),
  is_online boolean not null default false,
  current_lat double precision,
  current_lng double precision,
  current_location geography(Point, 4326),
  last_location_at timestamptz,
  rating numeric(3,2) not null default 0,
  total_trips integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.vehicles (
  id uuid primary key default uuid_generate_v4(),
  driver_id uuid not null references public.drivers(id) on delete cascade,
  brand text,
  model text,
  year integer,
  color text,
  plate text,
  category text,
  status text not null default 'pending',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.driver_documents (
  id uuid primary key default uuid_generate_v4(),
  driver_id uuid not null references public.drivers(id) on delete cascade,
  document_type text not null,
  file_url text,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  rejection_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.fare_settings (
  id uuid primary key default uuid_generate_v4(),
  city text not null,
  base_fare numeric(12,2) not null default 0,
  price_per_km numeric(12,2) not null default 0,
  price_per_minute numeric(12,2) not null default 0,
  minimum_fare numeric(12,2) not null default 0,
  platform_fee_percent numeric(5,2) not null default 0,
  search_radius_km numeric(8,2) not null default 5,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.admin_logs (
  id uuid primary key default uuid_generate_v4(),
  admin_id uuid references public.profiles(id),
  action text not null,
  entity text not null,
  entity_id uuid,
  metadata jsonb default '{}'::jsonb,
  created_at timestamptz not null default now()
);

-- =====================================================
-- Prepared tables for Etapa 2+
-- =====================================================

create table if not exists public.ride_requests (
  id uuid primary key default uuid_generate_v4(),
  client_id uuid not null references public.profiles(id),
  pickup_address text,
  pickup_lat double precision,
  pickup_lng double precision,
  pickup_location geography(Point, 4326),
  destination_address text,
  destination_lat double precision,
  destination_lng double precision,
  destination_location geography(Point, 4326),
  estimated_distance_km numeric(10,2),
  estimated_duration_min integer,
  estimated_price numeric(12,2),
  status text not null default 'searching' check (status in ('searching', 'accepted', 'driver_arriving', 'in_progress', 'completed', 'cancelled', 'expired')),
  selected_driver_id uuid references public.drivers(id),
  accepted_at timestamptz,
  cancelled_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.ride_offers (
  id uuid primary key default uuid_generate_v4(),
  ride_request_id uuid not null references public.ride_requests(id) on delete cascade,
  driver_id uuid not null references public.drivers(id),
  status text not null default 'pending' check (status in ('pending', 'accepted', 'rejected', 'expired')),
  sent_at timestamptz not null default now(),
  responded_at timestamptz,
  unique (ride_request_id, driver_id)
);

create table if not exists public.rides (
  id uuid primary key default uuid_generate_v4(),
  ride_request_id uuid unique references public.ride_requests(id),
  client_id uuid not null references public.profiles(id),
  driver_id uuid not null references public.drivers(id),
  vehicle_id uuid references public.vehicles(id),
  pickup_address text,
  pickup_lat double precision,
  pickup_lng double precision,
  destination_address text,
  destination_lat double precision,
  destination_lng double precision,
  started_at timestamptz,
  finished_at timestamptz,
  distance_km numeric(10,2),
  duration_min integer,
  final_price numeric(12,2),
  platform_fee numeric(12,2),
  driver_earning numeric(12,2),
  payment_method text,
  payment_status text not null default 'pending',
  status text not null default 'accepted' check (status in ('accepted', 'driver_arriving', 'in_progress', 'completed', 'cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.ride_locations (
  id uuid primary key default uuid_generate_v4(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  driver_id uuid not null references public.drivers(id),
  lat double precision not null,
  lng double precision not null,
  location geography(Point, 4326) not null,
  created_at timestamptz not null default now()
);

create table if not exists public.ratings (
  id uuid primary key default uuid_generate_v4(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  from_user_id uuid not null references public.profiles(id),
  to_user_id uuid not null references public.profiles(id),
  rating integer not null check (rating between 1 and 5),
  comment text,
  created_at timestamptz not null default now(),
  unique (ride_id, from_user_id, to_user_id)
);

create table if not exists public.payment_methods (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  type text not null,
  label text,
  is_default boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.support_tickets (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  ride_id uuid references public.rides(id),
  subject text not null,
  message text not null,
  status text not null default 'open',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- =====================================================
-- Indexes
-- =====================================================

create index if not exists idx_profiles_role on public.profiles(role);
create index if not exists idx_profiles_status on public.profiles(status);
create index if not exists idx_drivers_user_id on public.drivers(user_id);
create index if not exists idx_drivers_approval_online on public.drivers(approval_status, is_online);
create index if not exists idx_drivers_current_location on public.drivers using gist(current_location);
create index if not exists idx_vehicles_driver_id on public.vehicles(driver_id);
create index if not exists idx_driver_documents_driver_id on public.driver_documents(driver_id);
create index if not exists idx_fare_settings_active on public.fare_settings(active);
create index if not exists idx_ride_requests_client_id on public.ride_requests(client_id);
create index if not exists idx_ride_requests_status on public.ride_requests(status);
create index if not exists idx_ride_requests_pickup_location on public.ride_requests using gist(pickup_location);
create index if not exists idx_ride_offers_driver_id_status on public.ride_offers(driver_id, status);
create index if not exists idx_rides_client_id_status on public.rides(client_id, status);
create index if not exists idx_rides_driver_id_status on public.rides(driver_id, status);
create index if not exists idx_ride_locations_ride_id_created_at on public.ride_locations(ride_id, created_at desc);
create index if not exists idx_ride_locations_location on public.ride_locations using gist(location);

-- =====================================================
-- Updated_at triggers
-- =====================================================

drop trigger if exists trg_profiles_updated_at on public.profiles;
create trigger trg_profiles_updated_at before update on public.profiles
for each row execute function public.set_updated_at();

drop trigger if exists trg_drivers_updated_at on public.drivers;
create trigger trg_drivers_updated_at before update on public.drivers
for each row execute function public.set_updated_at();

drop trigger if exists trg_vehicles_updated_at on public.vehicles;
create trigger trg_vehicles_updated_at before update on public.vehicles
for each row execute function public.set_updated_at();

drop trigger if exists trg_driver_documents_updated_at on public.driver_documents;
create trigger trg_driver_documents_updated_at before update on public.driver_documents
for each row execute function public.set_updated_at();

drop trigger if exists trg_fare_settings_updated_at on public.fare_settings;
create trigger trg_fare_settings_updated_at before update on public.fare_settings
for each row execute function public.set_updated_at();

drop trigger if exists trg_ride_requests_updated_at on public.ride_requests;
create trigger trg_ride_requests_updated_at before update on public.ride_requests
for each row execute function public.set_updated_at();

drop trigger if exists trg_rides_updated_at on public.rides;
create trigger trg_rides_updated_at before update on public.rides
for each row execute function public.set_updated_at();

drop trigger if exists trg_support_tickets_updated_at on public.support_tickets;
create trigger trg_support_tickets_updated_at before update on public.support_tickets
for each row execute function public.set_updated_at();

-- =====================================================
-- Auth helpers/RPCs
-- =====================================================

create or replace function public.is_admin()
returns boolean
language sql
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles p
    where p.id = auth.uid()
      and p.role = 'admin'
      and p.status = 'active'
  );
$$;

create or replace function public.is_driver_approved()
returns boolean
language sql
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.drivers d
    join public.profiles p on p.id = d.user_id
    where d.user_id = auth.uid()
      and p.role = 'driver'
      and p.status = 'active'
      and d.approval_status = 'approved'
  );
$$;

create or replace function public.set_driver_online(p_status boolean)
returns public.drivers
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
begin
  if not public.is_driver_approved() then
    raise exception 'Motorista não aprovado para ficar online.';
  end if;

  update public.drivers
     set is_online = p_status,
         last_location_at = case when p_status then now() else last_location_at end
   where user_id = auth.uid()
   returning * into v_driver;

  return v_driver;
end;
$$;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, name, phone, role, status)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'name', ''),
    coalesce(new.raw_user_meta_data ->> 'phone', ''),
    coalesce(new.raw_user_meta_data ->> 'role', 'client'),
    'active'
  )
  on conflict (id) do nothing;

  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- =====================================================
-- RLS
-- =====================================================

alter table public.profiles enable row level security;
alter table public.drivers enable row level security;
alter table public.vehicles enable row level security;
alter table public.driver_documents enable row level security;
alter table public.fare_settings enable row level security;
alter table public.admin_logs enable row level security;
alter table public.ride_requests enable row level security;
alter table public.ride_offers enable row level security;
alter table public.rides enable row level security;
alter table public.ride_locations enable row level security;
alter table public.ratings enable row level security;
alter table public.payment_methods enable row level security;
alter table public.support_tickets enable row level security;

-- profiles
drop policy if exists "profiles_select_own_or_admin" on public.profiles;
create policy "profiles_select_own_or_admin"
on public.profiles for select
to authenticated
using (id = auth.uid() or public.is_admin());

drop policy if exists "profiles_update_own_basic_or_admin" on public.profiles;
create policy "profiles_update_own_basic_or_admin"
on public.profiles for update
to authenticated
using (id = auth.uid() or public.is_admin())
with check (id = auth.uid() or public.is_admin());

-- drivers
drop policy if exists "drivers_select_own_or_admin" on public.drivers;
create policy "drivers_select_own_or_admin"
on public.drivers for select
to authenticated
using (user_id = auth.uid() or public.is_admin());

drop policy if exists "drivers_insert_own" on public.drivers;
create policy "drivers_insert_own"
on public.drivers for insert
to authenticated
with check (user_id = auth.uid());

drop policy if exists "drivers_update_own_or_admin" on public.drivers;
create policy "drivers_update_own_or_admin"
on public.drivers for update
to authenticated
using (user_id = auth.uid() or public.is_admin())
with check (
  public.is_admin()
  or (
    user_id = auth.uid()
    and (
      approval_status = (select d.approval_status from public.drivers d where d.id = drivers.id)
    )
  )
);

-- vehicles
drop policy if exists "vehicles_select_own_or_admin" on public.vehicles;
create policy "vehicles_select_own_or_admin"
on public.vehicles for select
to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = vehicles.driver_id and d.user_id = auth.uid()
  )
);

drop policy if exists "vehicles_insert_own" on public.vehicles;
create policy "vehicles_insert_own"
on public.vehicles for insert
to authenticated
with check (
  exists (
    select 1 from public.drivers d
    where d.id = vehicles.driver_id and d.user_id = auth.uid()
  )
);

drop policy if exists "vehicles_update_own_or_admin" on public.vehicles;
create policy "vehicles_update_own_or_admin"
on public.vehicles for update
to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = vehicles.driver_id and d.user_id = auth.uid()
  )
)
with check (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = vehicles.driver_id and d.user_id = auth.uid()
  )
);

-- driver_documents
drop policy if exists "driver_documents_select_own_or_admin" on public.driver_documents;
create policy "driver_documents_select_own_or_admin"
on public.driver_documents for select
to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = driver_documents.driver_id and d.user_id = auth.uid()
  )
);

drop policy if exists "driver_documents_insert_own" on public.driver_documents;
create policy "driver_documents_insert_own"
on public.driver_documents for insert
to authenticated
with check (
  exists (
    select 1 from public.drivers d
    where d.id = driver_documents.driver_id and d.user_id = auth.uid()
  )
);

drop policy if exists "driver_documents_update_own_or_admin" on public.driver_documents;
create policy "driver_documents_update_own_or_admin"
on public.driver_documents for update
to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = driver_documents.driver_id and d.user_id = auth.uid()
  )
)
with check (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = driver_documents.driver_id and d.user_id = auth.uid()
  )
);

-- fare_settings
drop policy if exists "fare_settings_read_authenticated" on public.fare_settings;
create policy "fare_settings_read_authenticated"
on public.fare_settings for select
to authenticated
using (active = true or public.is_admin());

drop policy if exists "fare_settings_admin_write" on public.fare_settings;
create policy "fare_settings_admin_write"
on public.fare_settings for all
to authenticated
using (public.is_admin())
with check (public.is_admin());

-- admin_logs
drop policy if exists "admin_logs_admin_read" on public.admin_logs;
create policy "admin_logs_admin_read"
on public.admin_logs for select
to authenticated
using (public.is_admin());

drop policy if exists "admin_logs_admin_insert" on public.admin_logs;
create policy "admin_logs_admin_insert"
on public.admin_logs for insert
to authenticated
with check (public.is_admin());

-- ride_requests prepared
drop policy if exists "ride_requests_select_related_or_admin" on public.ride_requests;
create policy "ride_requests_select_related_or_admin"
on public.ride_requests for select
to authenticated
using (
  public.is_admin()
  or client_id = auth.uid()
  or exists (
    select 1 from public.drivers d
    where d.id = ride_requests.selected_driver_id and d.user_id = auth.uid()
  )
);

-- ride_offers prepared
drop policy if exists "ride_offers_select_driver_or_admin" on public.ride_offers;
create policy "ride_offers_select_driver_or_admin"
on public.ride_offers for select
to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = ride_offers.driver_id and d.user_id = auth.uid()
  )
);

-- rides prepared
drop policy if exists "rides_select_related_or_admin" on public.rides;
create policy "rides_select_related_or_admin"
on public.rides for select
to authenticated
using (
  public.is_admin()
  or client_id = auth.uid()
  or exists (
    select 1 from public.drivers d
    where d.id = rides.driver_id and d.user_id = auth.uid()
  )
);

-- ride_locations prepared
drop policy if exists "ride_locations_select_related_or_admin" on public.ride_locations;
create policy "ride_locations_select_related_or_admin"
on public.ride_locations for select
to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.rides r
    where r.id = ride_locations.ride_id
      and (
        r.client_id = auth.uid()
        or exists (
          select 1 from public.drivers d
          where d.id = r.driver_id and d.user_id = auth.uid()
        )
      )
  )
);

-- ratings prepared
drop policy if exists "ratings_select_related_or_admin" on public.ratings;
create policy "ratings_select_related_or_admin"
on public.ratings for select
to authenticated
using (public.is_admin() or from_user_id = auth.uid() or to_user_id = auth.uid());

drop policy if exists "ratings_insert_own" on public.ratings;
create policy "ratings_insert_own"
on public.ratings for insert
to authenticated
with check (from_user_id = auth.uid());

-- payment_methods prepared
drop policy if exists "payment_methods_own" on public.payment_methods;
create policy "payment_methods_own"
on public.payment_methods for all
to authenticated
using (user_id = auth.uid() or public.is_admin())
with check (user_id = auth.uid() or public.is_admin());

-- support_tickets prepared
drop policy if exists "support_tickets_own_or_admin" on public.support_tickets;
create policy "support_tickets_own_or_admin"
on public.support_tickets for all
to authenticated
using (user_id = auth.uid() or public.is_admin())
with check (user_id = auth.uid() or public.is_admin());

-- =====================================================
-- Storage bucket scaffold
-- =====================================================

insert into storage.buckets (id, name, public)
values ('driver-documents', 'driver-documents', false)
on conflict (id) do nothing;

-- Storage policies can be refined in Etapa 2/3 after document flow is finalized.
