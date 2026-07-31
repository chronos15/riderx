-- Hotfix Etapa 9.1
-- Corrige a geração do token de compartilhamento em projetos Supabase nos
-- quais pgcrypto está instalado fora do search_path da função.

create or replace function public.create_ride_share_token_rpc(p_ride_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ride public.rides;
  v_driver_id uuid;
  v_hours integer := 24;
  v_token public.ride_share_tokens;
begin
  if auth.uid() is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select id
    into v_driver_id
    from public.drivers
   where user_id = auth.uid()
   limit 1;

  select *
    into v_ride
    from public.rides
   where id = p_ride_id;

  if not found then
    raise exception 'Corrida não encontrada.';
  end if;

  if not (
    v_ride.client_id = auth.uid()
    or v_ride.driver_id = v_driver_id
  ) then
    raise exception 'Sem permissão para compartilhar esta viagem.';
  end if;

  if v_ride.status not in (
    'driver_arriving',
    'driver_arrived',
    'in_progress'
  ) then
    raise exception 'A viagem não está disponível para compartilhamento.';
  end if;

  select share_token_hours
    into v_hours
    from public.ride_safety_settings
   where id = 1;

  update public.ride_share_tokens
     set revoked_at = now()
   where ride_id = p_ride_id
     and owner_user_id = auth.uid()
     and revoked_at is null;

  insert into public.ride_share_tokens (
    ride_id,
    owner_user_id,
    token,
    expires_at
  )
  values (
    p_ride_id,
    auth.uid(),
    replace(gen_random_uuid()::text, '-', '')
      || replace(gen_random_uuid()::text, '-', ''),
    now() + make_interval(hours => coalesce(v_hours, 24))
  )
  returning * into v_token;

  return jsonb_build_object('share', to_jsonb(v_token));
end;
$$;

grant execute
  on function public.create_ride_share_token_rpc(uuid)
  to authenticated;
