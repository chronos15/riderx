-- Rider X 10.39.5 — compartilha em tempo real a rota principal escolhida pelo motorista.

create table if not exists public.ride_navigation_routes (
  ride_id uuid primary key references public.rides(id) on delete cascade,
  driver_id uuid not null references public.drivers(id) on delete cascade,
  route_id text,
  encoded_polyline text not null,
  geometry_format text not null default 'polyline6'
    check (geometry_format in ('polyline5', 'polyline6')),
  distance_m double precision,
  duration_s double precision,
  heading_to_pickup boolean not null default false,
  updated_at timestamptz not null default now()
);

create index if not exists ride_navigation_routes_driver_idx
  on public.ride_navigation_routes(driver_id, updated_at desc);

alter table public.ride_navigation_routes enable row level security;

drop policy if exists "ride_navigation_routes_select_related" on public.ride_navigation_routes;
create policy "ride_navigation_routes_select_related"
on public.ride_navigation_routes for select
to authenticated
using (
  public.is_admin()
  or exists (
    select 1
    from public.rides r
    where r.id = ride_navigation_routes.ride_id
      and (
        r.client_id = auth.uid()
        or exists (
          select 1 from public.drivers d
          where d.id = r.driver_id and d.user_id = auth.uid()
        )
      )
  )
);

drop policy if exists "ride_navigation_routes_driver_insert" on public.ride_navigation_routes;
create policy "ride_navigation_routes_driver_insert"
on public.ride_navigation_routes for insert
to authenticated
with check (
  exists (
    select 1
    from public.rides r
    join public.drivers d on d.id = r.driver_id
    where r.id = ride_navigation_routes.ride_id
      and d.id = ride_navigation_routes.driver_id
      and d.user_id = auth.uid()
      and r.status in ('accepted','driver_arriving','driver_arrived','in_progress')
  )
);

drop policy if exists "ride_navigation_routes_driver_update" on public.ride_navigation_routes;
create policy "ride_navigation_routes_driver_update"
on public.ride_navigation_routes for update
to authenticated
using (
  exists (
    select 1
    from public.rides r
    join public.drivers d on d.id = r.driver_id
    where r.id = ride_navigation_routes.ride_id
      and d.id = ride_navigation_routes.driver_id
      and d.user_id = auth.uid()
      and r.status in ('accepted','driver_arriving','driver_arrived','in_progress')
  )
)
with check (
  exists (
    select 1
    from public.rides r
    join public.drivers d on d.id = r.driver_id
    where r.id = ride_navigation_routes.ride_id
      and d.id = ride_navigation_routes.driver_id
      and d.user_id = auth.uid()
      and r.status in ('accepted','driver_arriving','driver_arrived','in_progress')
  )
);

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin
      alter publication supabase_realtime add table public.ride_navigation_routes;
    exception
      when duplicate_object then null;
      when undefined_object then null;
    end;
  end if;
end $$;

create or replace function public.upsert_ride_navigation_route_rpc(
  p_ride_id uuid,
  p_route_id text,
  p_encoded_polyline text,
  p_geometry_format text default 'polyline6',
  p_distance_m double precision default null,
  p_duration_s double precision default null,
  p_heading_to_pickup boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver_id uuid;
  v_row public.ride_navigation_routes;
begin
  if auth.uid() is null then
    raise exception 'Usuário não autenticado.';
  end if;
  if nullif(trim(p_encoded_polyline), '') is null then
    raise exception 'Geometria da rota é obrigatória.';
  end if;
  if p_geometry_format not in ('polyline5', 'polyline6') then
    raise exception 'Formato de geometria inválido.';
  end if;

  select d.id into v_driver_id
  from public.rides r
  join public.drivers d on d.id = r.driver_id
  where r.id = p_ride_id
    and d.user_id = auth.uid()
    and r.status in ('accepted','driver_arriving','driver_arrived','in_progress')
  limit 1;

  if v_driver_id is null then
    raise exception 'Corrida ativa não encontrada para o motorista.';
  end if;

  insert into public.ride_navigation_routes (
    ride_id, driver_id, route_id, encoded_polyline, geometry_format,
    distance_m, duration_s, heading_to_pickup, updated_at
  ) values (
    p_ride_id, v_driver_id, p_route_id, p_encoded_polyline, p_geometry_format,
    p_distance_m, p_duration_s, coalesce(p_heading_to_pickup, false), now()
  )
  on conflict (ride_id) do update set
    driver_id = excluded.driver_id,
    route_id = excluded.route_id,
    encoded_polyline = excluded.encoded_polyline,
    geometry_format = excluded.geometry_format,
    distance_m = excluded.distance_m,
    duration_s = excluded.duration_s,
    heading_to_pickup = excluded.heading_to_pickup,
    updated_at = now()
  returning * into v_row;

  return to_jsonb(v_row);
end;
$$;

revoke all on function public.upsert_ride_navigation_route_rpc(
  uuid, text, text, text, double precision, double precision, boolean
) from public, anon;

grant execute on function public.upsert_ride_navigation_route_rpc(
  uuid, text, text, text, double precision, double precision, boolean
) to authenticated;

notify pgrst, 'reload schema';
