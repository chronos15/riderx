-- Uber Clone MVP - Etapa 3 hotfix
-- Corrige restauração de corrida ativa após refresh e libera modo teste do motorista.

create extension if not exists pgcrypto;
create extension if not exists postgis;

-- Evita dependência de uuid-ossp nas novas funções/seeds.
alter table if exists public.drivers alter column id set default gen_random_uuid();
alter table if exists public.vehicles alter column id set default gen_random_uuid();
alter table if exists public.driver_documents alter column id set default gen_random_uuid();
alter table if exists public.ride_requests alter column id set default gen_random_uuid();
alter table if exists public.ride_offers alter column id set default gen_random_uuid();
alter table if exists public.rides alter column id set default gen_random_uuid();
alter table if exists public.ride_locations alter column id set default gen_random_uuid();
alter table if exists public.ratings alter column id set default gen_random_uuid();
alter table if exists public.payment_methods alter column id set default gen_random_uuid();
alter table if exists public.support_tickets alter column id set default gen_random_uuid();
alter table if exists public.admin_logs alter column id set default gen_random_uuid();
alter table if exists public.fare_settings alter column id set default gen_random_uuid();

insert into public.fare_settings (
  id, city, base_fare, price_per_km, price_per_minute, minimum_fare, platform_fee_percent, search_radius_km, active
)
select gen_random_uuid(), 'São Paulo', 6.50, 2.35, 0.45, 12.00, 15.00, 5.00, true
where not exists (select 1 from public.fare_settings where active = true);

-- Corrige a estimativa para não depender de uuid_generate_v4() quando não houver tarifa ativa.
create or replace function public.calculate_ride_estimate(
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_city text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_fare public.fare_settings;
  v_distance numeric(10,2);
  v_duration integer;
  v_price numeric(12,2);
begin
  select * into v_fare
  from public.fare_settings
  where active = true
    and (p_city is null or city = p_city)
  order by created_at desc
  limit 1;

  if not found then
    v_fare.id := gen_random_uuid();
    v_fare.city := coalesce(p_city, 'Padrão');
    v_fare.base_fare := 6.50;
    v_fare.price_per_km := 2.35;
    v_fare.price_per_minute := 0.45;
    v_fare.minimum_fare := 12.00;
    v_fare.platform_fee_percent := 15.00;
    v_fare.search_radius_km := 5.00;
    v_fare.active := true;
    v_fare.created_at := now();
    v_fare.updated_at := now();
  end if;

  v_distance := public.haversine_km(p_pickup_lat, p_pickup_lng, p_destination_lat, p_destination_lng);
  v_duration := greatest(5, ceil((v_distance / 32.0) * 60.0)::integer);
  v_price := greatest(
    v_fare.minimum_fare,
    round((v_fare.base_fare + (v_distance * v_fare.price_per_km) + (v_duration * v_fare.price_per_minute))::numeric, 2)
  );

  return jsonb_build_object(
    'distance_km', v_distance,
    'duration_min', v_duration,
    'estimated_price', v_price,
    'base_fare', v_fare.base_fare,
    'price_per_km', v_fare.price_per_km,
    'price_per_minute', v_fare.price_per_minute,
    'minimum_fare', v_fare.minimum_fare,
    'platform_fee_percent', v_fare.platform_fee_percent,
    'search_radius_km', v_fare.search_radius_km
  );
end;
$$;

-- Retorna a corrida ativa do cliente logado para restaurar o estado do app depois de atualizar/fechar.
create or replace function public.get_my_active_ride_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_request public.ride_requests;
  v_ride public.rides;
  v_offers_count integer := 0;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_request
  from public.ride_requests rr
  where rr.client_id = v_user_id
    and rr.status in ('searching', 'accepted', 'driver_arriving', 'in_progress')
  order by rr.created_at desc
  limit 1;

  if not found then
    return jsonb_build_object(
      'ride_request', null,
      'ride', null,
      'offers_count', 0
    );
  end if;

  select * into v_ride
  from public.rides r
  where r.ride_request_id = v_request.id
  order by r.created_at desc
  limit 1;

  select count(*)::integer into v_offers_count
  from public.ride_offers ro
  where ro.ride_request_id = v_request.id;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', case when v_ride.id is null then null else to_jsonb(v_ride) end,
    'offers_count', coalesce(v_offers_count, 0)
  );
end;
$$;

-- Função de desenvolvimento/teste: cria/libera o cadastro do motorista atual.
-- Use apenas enquanto o projeto estiver em modo MVP/teste.
create or replace function public.dev_approve_current_driver_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile public.profiles;
  v_driver public.drivers;
  v_vehicle public.vehicles;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_profile from public.profiles where id = v_user_id;

  if not found then
    insert into public.profiles (id, name, role, status)
    values (v_user_id, 'Motorista teste', 'driver', 'active')
    returning * into v_profile;
  else
    update public.profiles
       set role = case when role = 'admin' then role else 'driver' end,
           status = 'active',
           updated_at = now()
     where id = v_user_id
     returning * into v_profile;
  end if;

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  limit 1;

  if not found then
    insert into public.drivers (
      id,
      user_id,
      document_number,
      approval_status,
      is_online,
      rating,
      total_trips
    ) values (
      gen_random_uuid(),
      v_user_id,
      'TESTE',
      'approved',
      false,
      5,
      0
    )
    returning * into v_driver;
  else
    update public.drivers
       set approval_status = 'approved',
           updated_at = now()
     where id = v_driver.id
     returning * into v_driver;
  end if;

  select * into v_vehicle
  from public.vehicles
  where driver_id = v_driver.id
  order by created_at desc
  limit 1;

  if not found then
    insert into public.vehicles (
      id,
      driver_id,
      brand,
      model,
      year,
      color,
      plate,
      category,
      status
    ) values (
      gen_random_uuid(),
      v_driver.id,
      'Honda',
      'City',
      extract(year from now())::integer,
      'Prata',
      'TEST-1234',
      'X Compact',
      'approved'
    )
    returning * into v_vehicle;
  end if;

  return jsonb_build_object(
    'profile', to_jsonb(v_profile),
    'driver', to_jsonb(v_driver),
    'vehicle', to_jsonb(v_vehicle)
  );
end;
$$;

grant execute on function public.get_my_active_ride_rpc() to authenticated;
grant execute on function public.dev_approve_current_driver_rpc() to authenticated;

notify pgrst, 'reload schema';
