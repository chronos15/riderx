-- Etapa 6.9.3
-- Garante que o cliente receba uma posição inicial assim que o motorista aceita.

create or replace function public.accept_ride_rpc(p_ride_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_vehicle public.vehicles;
  v_request public.ride_requests;
  v_ride public.rides;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  for update;

  if not found then
    raise exception 'Cadastro de motorista não encontrado.';
  end if;

  if v_driver.approval_status <> 'approved' or v_driver.is_online is not true then
    raise exception 'Motorista precisa estar aprovado e online.';
  end if;

  if not exists (
    select 1 from public.ride_offers ro
    where ro.ride_request_id = p_ride_request_id
      and ro.driver_id = v_driver.id
      and ro.status = 'pending'
  ) then
    raise exception 'Oferta indisponível para este motorista.';
  end if;

  select * into v_request
  from public.ride_requests
  where id = p_ride_request_id
  for update;

  if not found or v_request.status <> 'searching' then
    raise exception 'Corrida não está mais disponível.';
  end if;

  select * into v_vehicle
  from public.vehicles
  where driver_id = v_driver.id
    and coalesce(status, 'active') in ('active', 'approved', 'pending')
  order by case when status in ('active', 'approved') then 0 else 1 end, created_at desc
  limit 1;

  update public.ride_requests
     set status = 'accepted',
         selected_driver_id = v_driver.id,
         accepted_at = now(),
         updated_at = now()
   where id = p_ride_request_id
   returning * into v_request;

  update public.ride_offers
     set status = 'accepted', responded_at = now()
   where ride_request_id = p_ride_request_id and driver_id = v_driver.id;

  update public.ride_offers
     set status = 'expired', responded_at = now()
   where ride_request_id = p_ride_request_id
     and driver_id <> v_driver.id
     and status = 'pending';

  insert into public.rides (
    ride_request_id,
    client_id,
    driver_id,
    vehicle_id,
    pickup_address,
    pickup_lat,
    pickup_lng,
    destination_address,
    destination_lat,
    destination_lng,
    distance_km,
    duration_min,
    final_price,
    payment_method,
    payment_status,
    vehicle_category,
    status
  ) values (
    v_request.id,
    v_request.client_id,
    v_driver.id,
    v_vehicle.id,
    v_request.pickup_address,
    v_request.pickup_lat,
    v_request.pickup_lng,
    v_request.destination_address,
    v_request.destination_lat,
    v_request.destination_lng,
    v_request.estimated_distance_km,
    v_request.estimated_duration_min,
    v_request.estimated_price,
    v_request.payment_method,
    'pending',
    v_request.vehicle_category,
    'driver_arriving'
  ) returning * into v_ride;

  -- A primeira posição já fica disponível para o cliente imediatamente.
  if v_driver.current_lat is not null and v_driver.current_lng is not null then
    insert into public.ride_locations (
      ride_id,
      driver_id,
      lat,
      lng,
      location,
      created_at
    ) values (
      v_ride.id,
      v_driver.id,
      v_driver.current_lat,
      v_driver.current_lng,
      st_setsrid(st_makepoint(v_driver.current_lng, v_driver.current_lat), 4326)::geography,
      now()
    );
  end if;

  update public.ride_requests
     set status = 'driver_arriving', updated_at = now()
   where id = v_request.id
   returning * into v_request;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', to_jsonb(v_ride),
    'driver', to_jsonb(v_driver),
    'vehicle', to_jsonb(v_vehicle)
  );
end;
$$;

grant execute on function public.accept_ride_rpc(uuid) to authenticated;

notify pgrst, 'reload schema';
