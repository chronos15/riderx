-- Rider X Hotfix 10.40.29
-- Uma única origem de telemetria durante Active Guidance: Mapbox enhancedLocation.

alter table public.ride_locations
  add column if not exists source text not null default 'unknown';

alter table public.drivers
  add column if not exists current_location_source text not null default 'unknown';

alter table public.ride_locations
  drop constraint if exists ride_locations_source_check,
  add constraint ride_locations_source_check
    check (source in ('mapbox_enhanced', 'geolocator', 'geolocator_fallback', 'unknown'));

alter table public.drivers
  drop constraint if exists drivers_current_location_source_check,
  add constraint drivers_current_location_source_check
    check (current_location_source in ('mapbox_enhanced', 'geolocator', 'geolocator_fallback', 'unknown'));

create index if not exists ride_locations_ride_source_recorded_idx
  on public.ride_locations (ride_id, source, recorded_at desc);

drop function if exists public.update_driver_location_rpc(
  double precision, double precision, double precision,
  double precision, double precision, timestamptz
);
drop function if exists public.update_driver_location_rpc(
  double precision, double precision, double precision,
  double precision, double precision, timestamptz, text
);

create or replace function public.update_driver_location_rpc(
  p_lat double precision,
  p_lng double precision,
  p_bearing double precision default null,
  p_speed_mps double precision default null,
  p_accuracy_m double precision default null,
  p_recorded_at timestamptz default null,
  p_source text default 'geolocator'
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
  v_recorded_at timestamptz := least(coalesce(p_recorded_at, now()), now() + interval '5 seconds');
  v_source text := lower(coalesce(nullif(trim(p_source), ''), 'unknown'));
begin
  if v_user_id is null then raise exception 'Usuário não autenticado.'; end if;
  if p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'Coordenada inválida.';
  end if;
  if v_source not in ('mapbox_enhanced', 'geolocator', 'geolocator_fallback', 'unknown') then
    v_source := 'unknown';
  end if;

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  limit 1;

  if not found or v_driver.approval_status <> 'approved' then
    raise exception 'Motorista não aprovado.';
  end if;

  if v_recorded_at < now() - interval '2 minutes' then
    return jsonb_build_object('ignored', true, 'reason', 'stale_location');
  end if;

  -- Impede uma leitura atrasada do fallback de sobrescrever a telemetria
  -- aprimorada mais recente já publicada pelo Mapbox.
  if v_driver.last_location_at is not null and (
    v_recorded_at < v_driver.last_location_at
    or (
      v_recorded_at = v_driver.last_location_at
      and coalesce(v_driver.current_location_source, 'unknown') = 'mapbox_enhanced'
      and v_source <> 'mapbox_enhanced'
    )
  ) then
    return jsonb_build_object('ignored', true, 'reason', 'out_of_order_location');
  end if;

  v_location := st_setsrid(st_makepoint(p_lng, p_lat), 4326)::geography;

  update public.drivers
     set current_lat = p_lat,
         current_lng = p_lng,
         current_bearing = coalesce(p_bearing, current_bearing, 0),
         current_location = v_location,
         current_location_source = v_source,
         last_location_at = v_recorded_at,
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
    insert into public.ride_locations (
      ride_id, driver_id, lat, lng, location,
      bearing, speed_mps, accuracy_m, recorded_at, source
    ) values (
      v_ride.id, v_driver.id, p_lat, p_lng, v_location,
      p_bearing,
      case when p_speed_mps is null then null else greatest(0, least(p_speed_mps, 90)) end,
      case when p_accuracy_m is null then null else greatest(0, least(p_accuracy_m, 500)) end,
      v_recorded_at,
      v_source
    );
  elsif v_driver.is_online is true then
    v_refresh := public.refresh_driver_available_offers_rpc();
  end if;

  return jsonb_build_object(
    'driver', to_jsonb(v_driver),
    'active_ride', case when v_ride.id is null then null else to_jsonb(v_ride) - 'boarding_code' end,
    'matching', v_refresh,
    'source', v_source
  );
end;
$$;

grant execute on function public.update_driver_location_rpc(
  double precision, double precision, double precision,
  double precision, double precision, timestamptz, text
) to authenticated;

notify pgrst, 'reload schema';
