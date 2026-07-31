-- RiderX Hotfix 10.35
-- A janela da chamada começa somente quando o card foi realmente apresentado
-- ao motorista. O tempo de transporte por Realtime/polling não é descontado.

alter table public.ride_offers
  add column if not exists presented_at timestamptz;

create index if not exists idx_ride_offers_driver_presentation
on public.ride_offers(driver_id, status, presented_at, visible_until);

-- A criação da oferta define somente a duração. A expiração passa a ser
-- iniciada explicitamente por present_driver_offer_rpc após o primeiro frame.
create or replace function public.prepare_dynamic_ride_offer()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_seconds integer;
begin
  select coalesce(
    (rr.operation_snapshot ->> 'offer_timeout_seconds')::integer,
    pos.offer_timeout_seconds
  )
  into v_seconds
  from public.ride_requests rr
  cross join public.platform_operation_settings pos
  where rr.id = new.ride_request_id
    and pos.id = 1;

  v_seconds := greatest(5, coalesce(v_seconds, 15));
  new.visible_duration_seconds := v_seconds;

  if tg_op = 'INSERT' then
    new.presented_at := null;
    new.visible_until := null;
  elsif new.status = 'pending' and (
    old.status is distinct from 'pending'
    or new.sent_at is distinct from old.sent_at
  ) then
    new.presented_at := null;
    new.visible_until := null;
  end if;

  return new;
end;
$$;

-- Ofertas pendentes antigas voltam para o estado "ainda não apresentadas".
update public.ride_offers
set presented_at = null,
    visible_until = null
where status = 'pending';

create or replace function public.present_driver_offer_rpc(
  p_ride_offer_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_offer public.ride_offers;
  v_request public.ride_requests;
  v_now timestamptz := clock_timestamp();
  v_seconds integer;
begin
  if auth.uid() is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_driver
  from public.drivers
  where user_id = auth.uid()
  limit 1;

  if v_driver.id is null then
    raise exception 'Cadastro de motorista não encontrado.';
  end if;

  select * into v_offer
  from public.ride_offers ro
  where ro.id = p_ride_offer_id
    and ro.driver_id = v_driver.id
  for update;

  if v_offer.id is not null then
    select * into v_request
    from public.ride_requests rr
    where rr.id = v_offer.ride_request_id;
  end if;

  if v_offer.id is null then
    raise exception 'Chamada não encontrada para este motorista.';
  end if;

  if v_offer.status <> 'pending' or v_request.status <> 'searching' then
    raise exception 'Esta chamada não está mais disponível.';
  end if;

  if coalesce(v_offer.snoozed_until, '-infinity'::timestamptz) > v_now then
    raise exception 'Esta chamada está temporariamente pausada.';
  end if;

  if coalesce(v_request.search_expires_at, v_request.created_at + interval '5 minutes') <= v_now then
    raise exception 'A busca desta corrida foi encerrada.';
  end if;

  v_seconds := greatest(5, coalesce(v_offer.visible_duration_seconds, 15));

  -- Idempotente: reconstruções do widget não renovam o tempo da mesma chamada.
  if v_offer.presented_at is null or v_offer.visible_until is null then
    update public.ride_offers
    set presented_at = v_now,
        visible_until = v_now + make_interval(secs => v_seconds)
    where id = v_offer.id
    returning * into v_offer;
  elsif coalesce(v_offer.visible_until, v_offer.presented_at) <= v_now then
    raise exception 'O tempo desta chamada expirou.';
  end if;

  return jsonb_build_object(
    'offer', to_jsonb(v_offer),
    'server_now', v_now,
    'visible_seconds', v_seconds,
    'message', 'Janela da chamada iniciada após apresentação ao motorista.'
  );
end;
$$;

-- Recupera/cria ofertas sem consumir a janela antes da apresentação.
create or replace function public.refresh_driver_dynamic_offers_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_legacy jsonb;
  v_driver public.drivers;
  v_offers jsonb := '[]'::jsonb;
  v_config jsonb;
  v_count integer := 0;
begin
  v_legacy := public.refresh_driver_available_offers_rpc();

  select * into v_driver
  from public.drivers
  where user_id = auth.uid()
  limit 1;

  if v_driver.id is null then
    raise exception 'Cadastro de motorista não encontrado.';
  end if;

  v_config := public.operation_config_for_region((
    select sr.id
    from public.service_regions sr
    where sr.active
      and sr.area is not null
      and v_driver.current_lat is not null
      and v_driver.current_lng is not null
      and st_covers(
        sr.area::geometry,
        st_setsrid(
          st_makepoint(v_driver.current_lng, v_driver.current_lat),
          4326
        )
      )
    order by sr.updated_at desc
    limit 1
  ));

  -- Limpa apresentações que realmente venceram. Elas entram em uma pausa
  -- curta antes de poderem voltar para a fila como uma nova apresentação.
  update public.ride_offers ro
  set snoozed_until = clock_timestamp() + make_interval(
        secs => greatest(5, coalesce(ro.visible_duration_seconds, 15))
      ),
      presented_at = null,
      visible_until = null,
      offer_attempts = coalesce(ro.offer_attempts, 0) + 1,
      responded_at = clock_timestamp(),
      priority_score = greatest(0, coalesce(ro.priority_score, 0) - 25)
  where ro.driver_id = v_driver.id
    and ro.status = 'pending'
    and ro.presented_at is not null
    and coalesce(ro.visible_until, ro.presented_at) <= clock_timestamp();

  select coalesce(jsonb_agg(item order by queue_position), '[]'::jsonb),
         count(*)::integer
  into v_offers, v_count
  from (
    select
      row_number() over (
        order by
          coalesce(ro.offer_attempts, 0),
          coalesce(ro.priority_score, 0) desc,
          coalesce(ro.distance_to_pickup_km, 9999),
          rr.created_at
      ) as queue_position,
      to_jsonb(ro) || jsonb_build_object(
        'ride_requests', to_jsonb(rr),
        'search_meta', public.dynamic_ride_search_meta(rr.id),
        'queue_position', row_number() over (
          order by
            coalesce(ro.offer_attempts, 0),
            coalesce(ro.priority_score, 0) desc,
            coalesce(ro.distance_to_pickup_km, 9999),
            rr.created_at
        ),
        'visible_seconds', ro.visible_duration_seconds,
        'client', jsonb_build_object(
          'name', split_part(coalesce(cp.name, 'Cliente'), ' ', 1),
          'rating', coalesce(cr.average_rating, 0),
          'ratings_count', coalesce(cr.ratings_count, 0)
        )
      ) as item
    from public.ride_offers ro
    join public.ride_requests rr on rr.id = ro.ride_request_id
    left join public.profiles cp on cp.id = rr.client_id
    left join lateral (
      select
        round(avg(r.rating)::numeric, 2) as average_rating,
        count(*)::integer as ratings_count
      from public.ratings r
      where r.to_user_id = rr.client_id
    ) cr on true
    where ro.driver_id = v_driver.id
      and ro.status = 'pending'
      and rr.status = 'searching'
      and coalesce(ro.snoozed_until, '-infinity'::timestamptz) <= clock_timestamp()
      and (
        ro.presented_at is null
        or coalesce(ro.visible_until, ro.presented_at) > clock_timestamp()
      )
      and coalesce(
        rr.search_expires_at,
        rr.created_at + interval '5 minutes'
      ) > clock_timestamp()
      and coalesce(ro.distance_to_pickup_km, 0) <=
          public.ride_search_radius_for_request(rr.id)
    order by
      coalesce(ro.offer_attempts, 0),
      coalesce(ro.priority_score, 0) desc,
      coalesce(ro.distance_to_pickup_km, 9999),
      rr.created_at
    limit 8
  ) q;

  return jsonb_build_object(
    'offers', v_offers,
    'pending_offers_count', v_count,
    'created_offers_count', coalesce(
      (v_legacy ->> 'created_offers_count')::integer,
      0
    ),
    'operation_config', v_config,
    'offer_visible_seconds', (v_config ->> 'offer_timeout_seconds')::integer,
    'message', case
      when v_count > 0 then 'Chamada pronta para ser apresentada ao motorista.'
      else 'Procurando chamadas dentro das regiões atendidas.'
    end,
    'driver', to_jsonb(v_driver)
  );
end;
$$;

create or replace function public.snooze_driver_offer_dynamic_rpc(
  p_ride_offer_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_offer public.ride_offers;
  v_seconds integer;
begin
  select * into v_driver
  from public.drivers
  where user_id = auth.uid()
  limit 1;

  if v_driver.id is null then
    raise exception 'Cadastro de motorista não encontrado.';
  end if;

  select greatest(5, coalesce(ro.visible_duration_seconds, 15))
  into v_seconds
  from public.ride_offers ro
  where ro.id = p_ride_offer_id
    and ro.driver_id = v_driver.id;

  update public.ride_offers
  set snoozed_until = clock_timestamp() + make_interval(secs => v_seconds),
      presented_at = null,
      visible_until = null,
      offer_attempts = coalesce(offer_attempts, 0) + 1,
      responded_at = clock_timestamp(),
      priority_score = greatest(0, coalesce(priority_score, 0) - 25)
  where id = p_ride_offer_id
    and driver_id = v_driver.id
    and status = 'pending'
  returning * into v_offer;

  return jsonb_build_object(
    'offer', case when v_offer.id is null then null else to_jsonb(v_offer) end,
    'message', case
      when v_offer.id is null then 'Oferta indisponível.'
      else 'Oferta pausada e retirada da tela.'
    end
  );
end;
$$;

-- O servidor só aceita uma chamada que já tenha sido apresentada e cuja
-- janela, iniciada naquele momento, ainda esteja ativa.
create or replace function public.assert_offer_acceptance_window()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.status = 'accepted' and old.status = 'pending' then
    if old.presented_at is null then
      raise exception 'A chamada ainda não foi apresentada ao motorista.';
    end if;
    if coalesce(old.snoozed_until, '-infinity'::timestamptz) > clock_timestamp()
       or coalesce(old.visible_until, old.presented_at) <= clock_timestamp() then
      raise exception 'O tempo desta chamada expirou.';
    end if;
  end if;
  return new;
end;
$$;

grant execute on function public.present_driver_offer_rpc(uuid) to authenticated;
grant execute on function public.refresh_driver_dynamic_offers_rpc() to authenticated;
grant execute on function public.snooze_driver_offer_dynamic_rpc(uuid) to authenticated;
