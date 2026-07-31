-- Uber Clone MVP - Etapa 6
-- Pagamento simulado, avaliação, suporte e histórico detalhado.
-- Esta migration mantém o MVP sem gateway real, mas prepara a estrutura para Stripe/Mercado Pago/Asaas.

create extension if not exists pgcrypto;

-- =====================================================
-- Ajustes de schema seguros/idempotentes
-- =====================================================

alter table public.rides
  add column if not exists paid_at timestamptz,
  add column if not exists payment_reference text,
  add column if not exists payment_provider text default 'simulated',
  add column if not exists cancel_reason text;

alter table public.ride_requests
  add column if not exists cancel_reason text,
  add column if not exists expired_at timestamptz;

alter table public.payment_methods
  add column if not exists provider text default 'simulated',
  add column if not exists external_id text,
  add column if not exists metadata jsonb default '{}'::jsonb;

alter table public.support_tickets
  add column if not exists priority text not null default 'normal' check (priority in ('low', 'normal', 'high', 'urgent')),
  add column if not exists category text not null default 'general';

create index if not exists idx_payment_methods_user_default on public.payment_methods(user_id, is_default desc, created_at desc);
create index if not exists idx_ratings_ride_from_user on public.ratings(ride_id, from_user_id);
create index if not exists idx_support_tickets_status_created on public.support_tickets(status, created_at desc);
create index if not exists idx_rides_finished_at on public.rides(finished_at desc);

-- =====================================================
-- Realtime para novas áreas operacionais
-- =====================================================

do $$
begin
  begin
    alter publication supabase_realtime add table public.ratings;
  exception when duplicate_object then null; when undefined_object then null;
  end;
  begin
    alter publication supabase_realtime add table public.support_tickets;
  exception when duplicate_object then null; when undefined_object then null;
  end;
  begin
    alter publication supabase_realtime add table public.payment_methods;
  exception when duplicate_object then null; when undefined_object then null;
  end;
end $$;

-- =====================================================
-- Helper para json de corrida com motorista, cliente e veículo
-- =====================================================

create or replace function public.ride_detail_json(p_ride_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ride public.rides;
  v_client public.profiles;
  v_driver public.drivers;
  v_driver_profile public.profiles;
  v_vehicle public.vehicles;
  v_rating public.ratings;
begin
  select * into v_ride from public.rides where id = p_ride_id;
  if not found then
    return null;
  end if;

  select * into v_client from public.profiles where id = v_ride.client_id;
  select * into v_driver from public.drivers where id = v_ride.driver_id;
  if v_driver.user_id is not null then
    select * into v_driver_profile from public.profiles where id = v_driver.user_id;
  end if;
  if v_ride.vehicle_id is not null then
    select * into v_vehicle from public.vehicles where id = v_ride.vehicle_id;
  end if;
  select * into v_rating from public.ratings where ride_id = p_ride_id and from_user_id = auth.uid() limit 1;

  return jsonb_build_object(
    'ride', to_jsonb(v_ride),
    'client', case when v_client.id is null then null else to_jsonb(v_client) end,
    'driver', case when v_driver.id is null then null else to_jsonb(v_driver) end,
    'driver_profile', case when v_driver_profile.id is null then null else to_jsonb(v_driver_profile) end,
    'vehicle', case when v_vehicle.id is null then null else to_jsonb(v_vehicle) end,
    'my_rating', case when v_rating.id is null then null else to_jsonb(v_rating) end
  );
end;
$$;

-- =====================================================
-- Cliente: histórico e detalhe
-- =====================================================

create or replace function public.get_my_ride_history_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_items jsonb;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select coalesce(jsonb_agg(
    to_jsonb(r) || jsonb_build_object(
      'driver_profile', to_jsonb(dp),
      'vehicle', to_jsonb(v),
      'my_rating', to_jsonb(rt)
    ) order by r.created_at desc
  ), '[]'::jsonb)
  into v_items
  from public.rides r
  left join public.drivers d on d.id = r.driver_id
  left join public.profiles dp on dp.id = d.user_id
  left join public.vehicles v on v.id = r.vehicle_id
  left join public.ratings rt on rt.ride_id = r.id and rt.from_user_id = v_user_id
  where r.client_id = v_user_id;

  return jsonb_build_object('items', coalesce(v_items, '[]'::jsonb));
end;
$$;

create or replace function public.get_my_ride_detail_rpc(p_ride_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver_id uuid;
  v_ride public.rides;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select d.id into v_driver_id from public.drivers d where d.user_id = v_user_id limit 1;

  select * into v_ride from public.rides where id = p_ride_id;
  if not found then
    raise exception 'Corrida não encontrada.';
  end if;

  if not (public.is_admin() or v_ride.client_id = v_user_id or v_ride.driver_id = v_driver_id) then
    raise exception 'Você não tem permissão para ver esta corrida.';
  end if;

  return public.ride_detail_json(p_ride_id);
end;
$$;

-- =====================================================
-- Pagamento simulado e métodos de pagamento
-- =====================================================

create or replace function public.list_my_payment_methods_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_items jsonb;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select coalesce(jsonb_agg(to_jsonb(pm) order by pm.is_default desc, pm.created_at desc), '[]'::jsonb)
  into v_items
  from public.payment_methods pm
  where pm.user_id = v_user_id;

  return jsonb_build_object('items', v_items);
end;
$$;

create or replace function public.upsert_payment_method_rpc(
  p_type text,
  p_label text,
  p_is_default boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_method public.payment_methods;
  v_type text := lower(coalesce(p_type, 'cash'));
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  if v_type not in ('cash', 'pix', 'card', 'wallet') then
    raise exception 'Tipo de pagamento inválido.';
  end if;

  if p_is_default then
    update public.payment_methods set is_default = false where user_id = v_user_id;
  end if;

  insert into public.payment_methods(user_id, type, label, is_default, provider, metadata)
  values (v_user_id, v_type, coalesce(nullif(trim(p_label), ''), upper(v_type)), coalesce(p_is_default, false), 'simulated', '{}'::jsonb)
  returning * into v_method;

  return jsonb_build_object('payment_method', to_jsonb(v_method));
end;
$$;

create or replace function public.confirm_simulated_payment_rpc(
  p_ride_id uuid,
  p_payment_method text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_ride public.rides;
  v_method text;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select * into v_ride
  from public.rides
  where id = p_ride_id
    and (client_id = v_user_id or exists(select 1 from public.drivers d where d.id = rides.driver_id and d.user_id = v_user_id) or public.is_admin())
  for update;

  if not found then
    raise exception 'Corrida não encontrada ou sem permissão.';
  end if;

  v_method := coalesce(nullif(trim(p_payment_method), ''), v_ride.payment_method, 'cash');

  update public.rides
     set payment_method = v_method,
         payment_status = 'paid',
         payment_provider = 'simulated',
         payment_reference = coalesce(payment_reference, 'SIM-' || upper(substr(replace(id::text, '-', ''), 1, 12))),
         paid_at = coalesce(paid_at, now()),
         updated_at = now()
   where id = p_ride_id
   returning * into v_ride;

  return jsonb_build_object('ride', to_jsonb(v_ride));
end;
$$;

-- Garante que finalizar corrida já deixa pagamento simulado confirmado.
create or replace function public.finish_ride_rpc(
  p_ride_id uuid,
  p_distance_km numeric default null,
  p_duration_min integer default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver_id uuid;
  v_ride public.rides;
  v_fare public.fare_settings;
  v_distance numeric(10,2);
  v_duration integer;
  v_final_price numeric(12,2);
  v_platform_fee numeric(12,2);
  v_driver_earning numeric(12,2);
begin
  select d.id into v_driver_id
  from public.drivers d
  where d.user_id = v_user_id
    and d.approval_status = 'approved';

  if v_driver_id is null then
    raise exception 'Motorista não aprovado.';
  end if;

  select * into v_ride
  from public.rides
  where id = p_ride_id
    and driver_id = v_driver_id
    and status = 'in_progress'
  for update;

  if not found then
    raise exception 'Corrida não encontrada para finalizar.';
  end if;

  select * into v_fare from public.fare_settings where active = true order by created_at desc limit 1;

  v_distance := coalesce(p_distance_km, v_ride.distance_km, 0);
  v_duration := coalesce(p_duration_min, v_ride.duration_min, 0);

  if found then
    v_final_price := greatest(
      v_fare.minimum_fare,
      round((v_fare.base_fare + (v_distance * v_fare.price_per_km) + (v_duration * v_fare.price_per_minute))::numeric, 2)
    );
    v_platform_fee := round((v_final_price * v_fare.platform_fee_percent / 100)::numeric, 2);
  else
    v_final_price := coalesce(v_ride.final_price, 0);
    v_platform_fee := 0;
  end if;

  v_driver_earning := greatest(0, v_final_price - v_platform_fee);

  update public.rides
     set status = 'completed',
         finished_at = now(),
         distance_km = v_distance,
         duration_min = v_duration,
         final_price = v_final_price,
         platform_fee = v_platform_fee,
         driver_earning = v_driver_earning,
         payment_status = 'paid',
         payment_provider = 'simulated',
         payment_reference = coalesce(payment_reference, 'SIM-' || upper(substr(replace(id::text, '-', ''), 1, 12))),
         paid_at = coalesce(paid_at, now()),
         updated_at = now()
   where id = p_ride_id
   returning * into v_ride;

  update public.ride_requests
     set status = 'completed', updated_at = now()
   where id = v_ride.ride_request_id;

  update public.drivers
     set total_trips = total_trips + 1,
         is_online = true,
         updated_at = now()
   where id = v_driver_id;

  return jsonb_build_object('ride', to_jsonb(v_ride));
end;
$$;

-- =====================================================
-- Avaliações
-- =====================================================

create or replace function public.submit_ride_rating_rpc(
  p_ride_id uuid,
  p_rating integer,
  p_comment text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver_id uuid;
  v_ride public.rides;
  v_to_user uuid;
  v_rating public.ratings;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  if p_rating < 1 or p_rating > 5 then
    raise exception 'Avaliação deve estar entre 1 e 5.';
  end if;

  select d.id into v_driver_id from public.drivers d where d.user_id = v_user_id limit 1;

  select * into v_ride from public.rides where id = p_ride_id and status = 'completed';
  if not found then
    raise exception 'Somente corridas finalizadas podem ser avaliadas.';
  end if;

  if v_ride.client_id = v_user_id then
    select d.user_id into v_to_user from public.drivers d where d.id = v_ride.driver_id;
  elsif v_ride.driver_id = v_driver_id then
    v_to_user := v_ride.client_id;
  else
    raise exception 'Você não tem permissão para avaliar esta corrida.';
  end if;

  insert into public.ratings(ride_id, from_user_id, to_user_id, rating, comment)
  values (p_ride_id, v_user_id, v_to_user, p_rating, nullif(trim(coalesce(p_comment, '')), ''))
  on conflict (ride_id, from_user_id, to_user_id) do update
    set rating = excluded.rating,
        comment = excluded.comment,
        created_at = now()
  returning * into v_rating;

  -- Atualiza média do motorista quando o avaliado é o motorista.
  update public.drivers d
     set rating = coalesce((
       select round(avg(r.rating)::numeric, 2)
       from public.ratings r
       where r.to_user_id = d.user_id
     ), 0),
     updated_at = now()
   where d.user_id = v_to_user;

  return jsonb_build_object('rating', to_jsonb(v_rating));
end;
$$;

create or replace function public.get_driver_ratings_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_items jsonb;
begin
  select * into v_driver from public.drivers where user_id = v_user_id limit 1;
  if not found then
    raise exception 'Motorista não encontrado.';
  end if;

  select coalesce(jsonb_agg(
    to_jsonb(r) || jsonb_build_object('from_profile', to_jsonb(p), 'ride', to_jsonb(rd))
    order by r.created_at desc
  ), '[]'::jsonb)
  into v_items
  from public.ratings r
  left join public.profiles p on p.id = r.from_user_id
  left join public.rides rd on rd.id = r.ride_id
  where r.to_user_id = v_user_id;

  return jsonb_build_object(
    'rating', v_driver.rating,
    'total_trips', v_driver.total_trips,
    'items', coalesce(v_items, '[]'::jsonb)
  );
end;
$$;

-- =====================================================
-- Suporte
-- =====================================================

create or replace function public.create_support_ticket_rpc(
  p_subject text,
  p_message text,
  p_ride_id uuid default null,
  p_category text default 'general',
  p_priority text default 'normal'
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_ticket public.support_tickets;
  v_ride public.rides;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  if nullif(trim(coalesce(p_subject, '')), '') is null or nullif(trim(coalesce(p_message, '')), '') is null then
    raise exception 'Informe assunto e mensagem.';
  end if;

  if p_ride_id is not null then
    select * into v_ride from public.rides where id = p_ride_id;
    if not found then
      raise exception 'Corrida vinculada não encontrada.';
    end if;
    if not (v_ride.client_id = v_user_id or exists(select 1 from public.drivers d where d.id = v_ride.driver_id and d.user_id = v_user_id) or public.is_admin()) then
      raise exception 'Você não tem permissão para abrir chamado nesta corrida.';
    end if;
  end if;

  insert into public.support_tickets(user_id, ride_id, subject, message, status, category, priority)
  values (
    v_user_id,
    p_ride_id,
    trim(p_subject),
    trim(p_message),
    'open',
    coalesce(nullif(trim(p_category), ''), 'general'),
    case when coalesce(p_priority, 'normal') in ('low', 'normal', 'high', 'urgent') then p_priority else 'normal' end
  )
  returning * into v_ticket;

  return jsonb_build_object('ticket', to_jsonb(v_ticket));
end;
$$;

create or replace function public.list_my_support_tickets_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_items jsonb;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.';
  end if;

  select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc), '[]'::jsonb)
  into v_items
  from public.support_tickets t
  where t.user_id = v_user_id;

  return jsonb_build_object('items', coalesce(v_items, '[]'::jsonb));
end;
$$;

-- =====================================================
-- Motorista: ganhos reais do dia
-- =====================================================

create or replace function public.get_driver_earnings_summary_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_driver public.drivers;
  v_today date := current_date;
  v_total numeric(12,2) := 0;
  v_platform numeric(12,2) := 0;
  v_rides integer := 0;
  v_recent jsonb;
begin
  select * into v_driver from public.drivers where user_id = v_user_id limit 1;
  if not found then
    raise exception 'Motorista não encontrado.';
  end if;

  select
    coalesce(sum(driver_earning), 0)::numeric(12,2),
    coalesce(sum(platform_fee), 0)::numeric(12,2),
    count(*)::integer
  into v_total, v_platform, v_rides
  from public.rides r
  where r.driver_id = v_driver.id
    and r.status = 'completed'
    and (r.finished_at at time zone 'UTC')::date = v_today;

  select coalesce(jsonb_agg(to_jsonb(x) order by x.finished_at desc nulls last, x.created_at desc), '[]'::jsonb)
  into v_recent
  from (
    select *
    from public.rides r
    where r.driver_id = v_driver.id
    order by r.created_at desc
    limit 20
  ) x;

  return jsonb_build_object(
    'today_total', v_total,
    'today_platform_fee', v_platform,
    'today_rides', v_rides,
    'rating', v_driver.rating,
    'total_trips', v_driver.total_trips,
    'recent_rides', coalesce(v_recent, '[]'::jsonb)
  );
end;
$$;

-- =====================================================
-- Admin: operação financeira, suporte e avaliações
-- =====================================================

create or replace function public.admin_financial_overview_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_today date := current_date;
  v_today_gmv numeric(12,2) := 0;
  v_today_fee numeric(12,2) := 0;
  v_today_driver numeric(12,2) := 0;
  v_completed_today integer := 0;
  v_open_tickets integer := 0;
  v_avg_rating numeric(4,2) := 0;
begin
  if not public.is_admin() then
    raise exception 'Apenas admin.';
  end if;

  select
    coalesce(sum(final_price), 0)::numeric(12,2),
    coalesce(sum(platform_fee), 0)::numeric(12,2),
    coalesce(sum(driver_earning), 0)::numeric(12,2),
    count(*)::integer
  into v_today_gmv, v_today_fee, v_today_driver, v_completed_today
  from public.rides r
  where r.status = 'completed'
    and (r.finished_at at time zone 'UTC')::date = v_today;

  select count(*)::integer into v_open_tickets from public.support_tickets where status = 'open';
  select coalesce(round(avg(rating)::numeric, 2), 0) into v_avg_rating from public.ratings;

  return jsonb_build_object(
    'today_gmv', v_today_gmv,
    'today_platform_fee', v_today_fee,
    'today_driver_earnings', v_today_driver,
    'completed_today', v_completed_today,
    'open_tickets', v_open_tickets,
    'avg_rating', v_avg_rating
  );
end;
$$;

-- Grants

grant execute on function public.ride_detail_json(uuid) to authenticated;
grant execute on function public.get_my_ride_history_rpc() to authenticated;
grant execute on function public.get_my_ride_detail_rpc(uuid) to authenticated;
grant execute on function public.list_my_payment_methods_rpc() to authenticated;
grant execute on function public.upsert_payment_method_rpc(text, text, boolean) to authenticated;
grant execute on function public.confirm_simulated_payment_rpc(uuid, text) to authenticated;
grant execute on function public.finish_ride_rpc(uuid, numeric, integer) to authenticated;
grant execute on function public.submit_ride_rating_rpc(uuid, integer, text) to authenticated;
grant execute on function public.get_driver_ratings_rpc() to authenticated;
grant execute on function public.create_support_ticket_rpc(text, text, uuid, text, text) to authenticated;
grant execute on function public.list_my_support_tickets_rpc() to authenticated;
grant execute on function public.get_driver_earnings_summary_rpc() to authenticated;
grant execute on function public.admin_financial_overview_rpc() to authenticated;

notify pgrst, 'reload schema';
