-- Rider X - Etapa 10.2
-- Pagamentos híbridos (método x momento x canal), confirmação física pelo
-- motorista e matching estritamente compatível.

create extension if not exists pgcrypto;
create extension if not exists postgis;

-- =====================================================
-- Termos financeiros da solicitação/corrida
-- =====================================================

alter table public.ride_requests
  add column if not exists payment_timing text not null default 'postpaid',
  add column if not exists payment_channel text not null default 'physical',
  add column if not exists payment_confirmation_mode text not null default 'driver',
  add column if not exists payment_terms_version integer not null default 2,
  add column if not exists payment_confirmed_by uuid references public.profiles(id),
  add column if not exists payment_confirmed_at timestamptz;

alter table public.rides
  add column if not exists payment_timing text not null default 'postpaid',
  add column if not exists payment_channel text not null default 'physical',
  add column if not exists payment_confirmation_mode text not null default 'driver',
  add column if not exists payment_terms_version integer not null default 2,
  add column if not exists payment_confirmed_by uuid references public.profiles(id),
  add column if not exists payment_confirmed_at timestamptz,
  add column if not exists physical_payment_snapshot jsonb not null default '{}'::jsonb;

alter table public.ride_requests
  drop constraint if exists ride_requests_payment_timing_check,
  drop constraint if exists ride_requests_payment_channel_check,
  drop constraint if exists ride_requests_payment_confirmation_mode_check;
alter table public.ride_requests
  add constraint ride_requests_payment_timing_check
    check (payment_timing in ('prepaid', 'postpaid')),
  add constraint ride_requests_payment_channel_check
    check (payment_channel in ('online', 'physical')),
  add constraint ride_requests_payment_confirmation_mode_check
    check (payment_confirmation_mode in ('gateway', 'driver'));

alter table public.rides
  drop constraint if exists rides_payment_timing_check,
  drop constraint if exists rides_payment_channel_check,
  drop constraint if exists rides_payment_confirmation_mode_check;
alter table public.rides
  add constraint rides_payment_timing_check
    check (payment_timing in ('prepaid', 'postpaid')),
  add constraint rides_payment_channel_check
    check (payment_channel in ('online', 'physical')),
  add constraint rides_payment_confirmation_mode_check
    check (payment_confirmation_mode in ('gateway', 'driver'));

-- Preserva o comportamento das corridas criadas nas versões anteriores.
update public.ride_requests
set payment_timing = case when payment_method in ('pix', 'card') then 'prepaid' else 'postpaid' end,
    payment_channel = case when payment_method in ('pix', 'card') then 'online' else 'physical' end,
    payment_confirmation_mode = case when payment_method in ('pix', 'card') then 'gateway' else 'driver' end,
    payment_terms_version = 2
where payment_terms_version < 2
   or (payment_method in ('pix', 'card') and payment_channel = 'physical')
   or (payment_method = 'cash' and payment_channel = 'online');

update public.rides
set payment_timing = case when payment_method in ('pix', 'card') then 'prepaid' else 'postpaid' end,
    payment_channel = case when payment_method in ('pix', 'card') then 'online' else 'physical' end,
    payment_confirmation_mode = case when payment_method in ('pix', 'card') then 'gateway' else 'driver' end,
    payment_terms_version = 2
where payment_terms_version < 2
   or (payment_method in ('pix', 'card') and payment_channel = 'physical')
   or (payment_method = 'cash' and payment_channel = 'online');

alter table public.payment_transactions
  add column if not exists payment_timing text not null default 'postpaid',
  add column if not exists payment_channel text not null default 'online',
  add column if not exists confirmation_source text not null default 'gateway',
  add column if not exists confirmed_by uuid references public.profiles(id),
  add column if not exists receipt_reference text,
  add column if not exists payment_purpose text not null default 'ride_fare';

alter table public.payment_transactions
  drop constraint if exists payment_transactions_timing_check,
  drop constraint if exists payment_transactions_channel_check,
  drop constraint if exists payment_transactions_confirmation_source_check,
  drop constraint if exists payment_transactions_purpose_check;
alter table public.payment_transactions
  add constraint payment_transactions_timing_check
    check (payment_timing in ('prepaid', 'postpaid')),
  add constraint payment_transactions_channel_check
    check (payment_channel in ('online', 'physical')),
  add constraint payment_transactions_confirmation_source_check
    check (confirmation_source in ('gateway', 'driver', 'admin')),
  add constraint payment_transactions_purpose_check
    check (payment_purpose in ('ride_fare', 'cancellation_fee'));

-- =====================================================
-- Capacidades financeiras do motorista
-- =====================================================

create table if not exists public.driver_payment_settings (
  driver_id uuid primary key references public.drivers(id) on delete cascade,
  physical_pix_key text,
  card_machine_label text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.driver_payment_capabilities (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references public.drivers(id) on delete cascade,
  method text not null check (method in ('pix', 'card', 'cash')),
  payment_timing text not null check (payment_timing in ('prepaid', 'postpaid')),
  payment_channel text not null check (payment_channel in ('online', 'physical')),
  enabled boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (driver_id, method, payment_timing, payment_channel),
  constraint driver_payment_capability_valid_combo
    check (not (method = 'cash' and payment_channel = 'online'))
);

create index if not exists idx_driver_payment_capabilities_matching
  on public.driver_payment_capabilities(
    method, payment_timing, payment_channel, driver_id
  ) where enabled;

alter table public.driver_payment_settings enable row level security;
alter table public.driver_payment_capabilities enable row level security;

drop policy if exists driver_payment_settings_owner_select on public.driver_payment_settings;
create policy driver_payment_settings_owner_select
on public.driver_payment_settings for select to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = driver_payment_settings.driver_id
      and d.user_id = auth.uid()
  )
);

drop policy if exists driver_payment_capabilities_owner_select on public.driver_payment_capabilities;
create policy driver_payment_capabilities_owner_select
on public.driver_payment_capabilities for select to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = driver_payment_capabilities.driver_id
      and d.user_id = auth.uid()
  )
);

drop policy if exists driver_payment_settings_no_direct_write on public.driver_payment_settings;
create policy driver_payment_settings_no_direct_write
on public.driver_payment_settings for all to authenticated
using (false) with check (false);

drop policy if exists driver_payment_capabilities_no_direct_write on public.driver_payment_capabilities;
create policy driver_payment_capabilities_no_direct_write
on public.driver_payment_capabilities for all to authenticated
using (false) with check (false);

-- Defaults compatíveis com a versão anterior. O motorista pode alterá-los.
insert into public.driver_payment_settings(driver_id)
select id from public.drivers
on conflict (driver_id) do nothing;

insert into public.driver_payment_capabilities(
  driver_id, method, payment_timing, payment_channel, enabled
)
select d.id, option.method, option.payment_timing, option.payment_channel,
       option.enabled
from public.drivers d
cross join (
  values
    ('pix',  'prepaid',  'online',  true),
    ('pix',  'postpaid', 'online',  false),
    ('pix',  'prepaid',  'physical', false),
    ('pix',  'postpaid', 'physical', false),
    ('card', 'prepaid',  'online',  true),
    ('card', 'postpaid', 'online',  false),
    ('card', 'prepaid',  'physical', false),
    ('card', 'postpaid', 'physical', false),
    ('cash', 'prepaid',  'physical', false),
    ('cash', 'postpaid', 'physical', true)
) as option(method, payment_timing, payment_channel, enabled)
on conflict (driver_id, method, payment_timing, payment_channel) do nothing;

create or replace function public.driver_accepts_payment_option(
  p_driver_id uuid,
  p_method text,
  p_timing text,
  p_channel text
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.driver_payment_capabilities c
    where c.driver_id = p_driver_id
      and c.method = lower(trim(p_method))
      and c.payment_timing = lower(trim(p_timing))
      and c.payment_channel = lower(trim(p_channel))
      and c.enabled
  );
$$;

revoke all on function public.driver_accepts_payment_option(uuid, text, text, text) from public;
grant execute on function public.driver_accepts_payment_option(uuid, text, text, text)
  to service_role;

create or replace function public.get_driver_payment_capabilities_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_settings public.driver_payment_settings;
  v_items jsonb;
begin
  select * into v_driver
  from public.drivers
  where user_id = auth.uid()
  limit 1;
  if not found then raise exception 'Cadastro de motorista nao encontrado.'; end if;

  insert into public.driver_payment_settings(driver_id)
  values (v_driver.id)
  on conflict (driver_id) do nothing;

  select * into v_settings
  from public.driver_payment_settings
  where driver_id = v_driver.id;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'method', option.method,
      'payment_timing', option.payment_timing,
      'payment_channel', option.payment_channel,
      'enabled', coalesce(c.enabled, false)
    )
    order by option.sort_order
  ), '[]'::jsonb)
  into v_items
  from (
    values
      ('pix',  'prepaid',  'online',  1),
      ('pix',  'postpaid', 'online',  2),
      ('pix',  'prepaid',  'physical', 3),
      ('pix',  'postpaid', 'physical', 4),
      ('card', 'prepaid',  'online',  5),
      ('card', 'postpaid', 'online',  6),
      ('card', 'prepaid',  'physical', 7),
      ('card', 'postpaid', 'physical', 8),
      ('cash', 'prepaid',  'physical', 9),
      ('cash', 'postpaid', 'physical', 10)
  ) as option(method, payment_timing, payment_channel, sort_order)
  left join public.driver_payment_capabilities c
    on c.driver_id = v_driver.id
   and c.method = option.method
   and c.payment_timing = option.payment_timing
   and c.payment_channel = option.payment_channel;

  return jsonb_build_object(
    'items', v_items,
    'physical_pix_key', v_settings.physical_pix_key,
    'card_machine_label', v_settings.card_machine_label
  );
end;
$$;

create or replace function public.save_driver_payment_capabilities_rpc(
  p_capabilities jsonb,
  p_physical_pix_key text default null,
  p_card_machine_label text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_item jsonb;
  v_method text;
  v_timing text;
  v_channel text;
  v_enabled boolean;
  v_enabled_count integer := 0;
  v_physical_pix_enabled boolean := false;
  v_physical_card_enabled boolean := false;
  v_pix_key text := nullif(trim(coalesce(p_physical_pix_key, '')), '');
  v_card_label text := nullif(trim(coalesce(p_card_machine_label, '')), '');
begin
  select * into v_driver
  from public.drivers
  where user_id = auth.uid()
  for update;
  if not found then raise exception 'Cadastro de motorista nao encontrado.'; end if;
  if jsonb_typeof(coalesce(p_capabilities, '[]'::jsonb)) <> 'array' then
    raise exception 'Lista de pagamentos invalida.';
  end if;
  if length(coalesce(v_pix_key, '')) > 140 or length(coalesce(v_card_label, '')) > 80 then
    raise exception 'Os dados do recebimento fisico excedem o tamanho permitido.';
  end if;

  -- Desabilita tudo antes de aplicar o snapshot integral enviado pelo app.
  update public.driver_payment_capabilities
     set enabled = false, updated_at = now()
   where driver_id = v_driver.id;

  for v_item in select value from jsonb_array_elements(p_capabilities)
  loop
    v_method := lower(trim(coalesce(v_item ->> 'method', '')));
    v_timing := lower(trim(coalesce(v_item ->> 'payment_timing', '')));
    v_channel := lower(trim(coalesce(v_item ->> 'payment_channel', '')));
    v_enabled := coalesce((v_item ->> 'enabled')::boolean, false);

    if v_method not in ('pix', 'card', 'cash')
       or v_timing not in ('prepaid', 'postpaid')
       or v_channel not in ('online', 'physical')
       or (v_method = 'cash' and v_channel = 'online') then
      raise exception 'Combinacao de pagamento invalida.';
    end if;

    insert into public.driver_payment_capabilities(
      driver_id, method, payment_timing, payment_channel, enabled
    ) values (
      v_driver.id, v_method, v_timing, v_channel, v_enabled
    )
    on conflict (driver_id, method, payment_timing, payment_channel)
    do update set enabled = excluded.enabled, updated_at = now();

  end loop;

  -- Recalcula a partir do estado persistido. Isso evita que itens duplicados
  -- ou uma carga adulterada façam a validação divergir do snapshot final.
  select
    count(*) filter (where enabled),
    coalesce(bool_or(enabled and method = 'pix' and payment_channel = 'physical'), false),
    coalesce(bool_or(enabled and method = 'card' and payment_channel = 'physical'), false)
  into v_enabled_count, v_physical_pix_enabled, v_physical_card_enabled
  from public.driver_payment_capabilities
  where driver_id = v_driver.id;

  if v_enabled_count = 0 then
    raise exception 'Ative pelo menos uma forma de pagamento.';
  end if;
  if v_physical_pix_enabled and v_pix_key is null then
    raise exception 'Informe a chave PIX usada nos recebimentos fisicos.';
  end if;
  if v_physical_card_enabled and v_card_label is null then
    raise exception 'Informe como identificar sua maquininha.';
  end if;

  insert into public.driver_payment_settings(
    driver_id, physical_pix_key, card_machine_label
  ) values (
    v_driver.id, v_pix_key, v_card_label
  )
  on conflict (driver_id) do update
    set physical_pix_key = excluded.physical_pix_key,
        card_machine_label = excluded.card_machine_label,
        updated_at = now();

  -- Uma mudança de preferência invalida chamadas ainda não aceitas.
  update public.ride_offers ro
     set status = 'expired',
         responded_at = coalesce(ro.responded_at, now())
    from public.ride_requests rr
   where ro.ride_request_id = rr.id
     and ro.driver_id = v_driver.id
     and ro.status = 'pending'
     and not public.driver_accepts_payment_option(
       v_driver.id, rr.payment_method, rr.payment_timing, rr.payment_channel
     );

  insert into public.admin_logs(admin_id, action, entity, entity_id, metadata)
  values (
    auth.uid(), 'driver_payment_capabilities_updated', 'drivers', v_driver.id,
    jsonb_build_object('enabled_count', v_enabled_count)
  );

  return public.get_driver_payment_capabilities_rpc();
end;
$$;

grant execute on function public.get_driver_payment_capabilities_rpc() to authenticated;
grant execute on function public.save_driver_payment_capabilities_rpc(jsonb, text, text)
  to authenticated;

-- =====================================================
-- Matching: nunca cria/aceita oferta incompatível
-- =====================================================

create or replace function public.upsert_driver_offer_for_request(
  p_driver_id uuid,
  p_ride_request_id uuid
)
returns integer
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_driver public.drivers;
  v_request public.ride_requests;
  v_driver_location geography(Point, 4326);
  v_pickup geography(Point, 4326);
  v_distance numeric(10,2);
  v_priority numeric(12,4) := 0;
  v_existing_attempts integer := 0;
  v_row_count integer := 0;
begin
  select * into v_driver
  from public.drivers
  where id = p_driver_id
    and approval_status = 'approved'
    and is_online = true
  limit 1;
  if not found then return 0; end if;

  select * into v_request
  from public.ride_requests
  where id = p_ride_request_id
    and status = 'searching'
    and coalesce(
      search_expires_at,
      coalesce(search_started_at, created_at) + interval '5 minutes'
    ) > now()
  limit 1;
  if not found then return 0; end if;

  if not public.driver_accepts_payment_option(
    v_driver.id,
    v_request.payment_method,
    v_request.payment_timing,
    v_request.payment_channel
  ) then
    return 0;
  end if;

  v_driver_location := coalesce(
    v_driver.current_location,
    case when v_driver.current_lat is not null and v_driver.current_lng is not null
      then st_setsrid(
        st_makepoint(v_driver.current_lng, v_driver.current_lat), 4326
      )::geography
      else null
    end
  );
  v_pickup := coalesce(
    v_request.pickup_location,
    case when v_request.pickup_lat is not null and v_request.pickup_lng is not null
      then st_setsrid(
        st_makepoint(v_request.pickup_lng, v_request.pickup_lat), 4326
      )::geography
      else null
    end
  );
  v_distance := case
    when v_driver_location is not null and v_pickup is not null
      then round((st_distance(v_driver_location, v_pickup) / 1000)::numeric, 2)
    else null
  end;

  select coalesce(offer_attempts, 0) into v_existing_attempts
  from public.ride_offers
  where ride_request_id = p_ride_request_id
    and driver_id = p_driver_id
  limit 1;

  v_priority :=
    greatest(0, 200 - coalesce(v_distance, 80) * 4)
    + least(
      60,
      greatest(
        0,
        extract(epoch from (
          now() - coalesce(v_request.search_started_at, v_request.created_at, now())
        )) / 5
      )
    )
    + coalesce(v_driver.rating, 0) * 2
    - coalesce(v_existing_attempts, 0) * 18;

  insert into public.ride_offers(
    ride_request_id, driver_id, status, distance_to_pickup_km,
    sent_at, responded_at, snoozed_until, offer_attempts,
    priority_score, visible_duration_seconds
  ) values (
    p_ride_request_id, p_driver_id, 'pending', v_distance,
    now(), null, null, 0, v_priority, 15
  )
  on conflict (ride_request_id, driver_id) do update
    set status = case
          when public.ride_offers.status in ('accepted', 'rejected')
            then public.ride_offers.status
          else 'pending'
        end,
        distance_to_pickup_km = excluded.distance_to_pickup_km,
        priority_score = excluded.priority_score,
        visible_duration_seconds = excluded.visible_duration_seconds,
        sent_at = case
          when public.ride_offers.status in ('expired', 'cancelled') then now()
          else public.ride_offers.sent_at
        end,
        responded_at = case
          when public.ride_offers.status in ('expired', 'cancelled') then null
          else public.ride_offers.responded_at
        end
    where public.ride_offers.status <> 'accepted';

  get diagnostics v_row_count = row_count;
  return coalesce(v_row_count, 0);
end;
$$;

create or replace function public.assert_offer_payment_compatibility()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.ride_requests;
begin
  if new.status = 'accepted' and old.status = 'pending' then
    select * into v_request
    from public.ride_requests
    where id = new.ride_request_id;
    if not public.driver_accepts_payment_option(
      new.driver_id,
      v_request.payment_method,
      v_request.payment_timing,
      v_request.payment_channel
    ) then
      raise exception 'Esta corrida nao e compativel com seus pagamentos aceitos.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_assert_offer_payment_compatibility on public.ride_offers;
create trigger trg_assert_offer_payment_compatibility
before update of status on public.ride_offers
for each row execute function public.assert_offer_payment_compatibility();

update public.ride_offers ro
   set status = 'expired',
       responded_at = coalesce(ro.responded_at, now())
  from public.ride_requests rr
 where ro.ride_request_id = rr.id
   and ro.status = 'pending'
   and not public.driver_accepts_payment_option(
     ro.driver_id, rr.payment_method, rr.payment_timing, rr.payment_channel
   );

-- =====================================================
-- Solicitação híbrida
-- =====================================================

drop function if exists public.request_ride_rpc(
  text, double precision, double precision, text, double precision,
  double precision, text, text, text, numeric, integer
);

create or replace function public.request_ride_rpc(
  p_pickup_address text,
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_destination_address text,
  p_destination_lat double precision,
  p_destination_lng double precision,
  p_payment_method text default 'cash',
  p_payment_timing text default 'postpaid',
  p_payment_channel text default 'physical',
  p_city text default null,
  p_vehicle_category text default 'x_compact',
  p_estimated_distance_km numeric default null,
  p_estimated_duration_min integer default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user uuid := auth.uid();
  v_profile public.profiles;
  v_service jsonb;
  v_config jsonb;
  v_region_id uuid;
  v_category text := public.normalize_vehicle_category(p_vehicle_category);
  v_estimate jsonb;
  v_quote jsonb;
  v_distance numeric(10,2);
  v_duration integer;
  v_started timestamptz := now();
  v_method text := lower(trim(coalesce(p_payment_method, 'cash')));
  v_timing text := lower(trim(coalesce(p_payment_timing, 'postpaid')));
  v_channel text := lower(trim(coalesce(p_payment_channel, 'physical')));
  v_requires_gateway_before_search boolean;
  v_request public.ride_requests;
  v_offers integer := 0;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  if v_method not in ('pix', 'card', 'cash') then
    raise exception 'Forma de pagamento invalida.';
  end if;
  if v_timing not in ('prepaid', 'postpaid') then
    raise exception 'Momento do pagamento invalido.';
  end if;
  if v_channel not in ('online', 'physical') then
    raise exception 'Canal de pagamento invalido.';
  end if;
  if v_method = 'cash' and v_channel = 'online' then
    raise exception 'Dinheiro so pode ser pago fisicamente.';
  end if;
  v_requires_gateway_before_search :=
    v_channel = 'online' and v_timing = 'prepaid';

  select * into v_profile from public.profiles where id = v_user;
  if not found or v_profile.status <> 'active' then
    raise exception 'Perfil invalido ou bloqueado.';
  end if;
  if exists (
    select 1 from public.ride_requests
    where client_id = v_user
      and status in (
        'awaiting_payment', 'searching', 'accepted', 'driver_arriving',
        'driver_arrived', 'in_progress'
      )
  ) then
    raise exception 'Voce ja possui uma corrida ou pagamento em andamento.';
  end if;

  v_service := public.check_route_serviceability(
    p_pickup_lat, p_pickup_lng,
    p_destination_lat, p_destination_lng, p_city
  );
  if coalesce((v_service ->> 'serviceable')::boolean, false) is not true then
    raise exception '%', v_service ->> 'message';
  end if;
  if not (v_service -> 'category_codes' ? v_category) then
    raise exception 'A categoria selecionada nao atende esta rota.';
  end if;

  v_region_id := (v_service -> 'pickup_region' ->> 'id')::uuid;
  v_config := v_service -> 'operation_config';
  v_estimate := public.calculate_ride_estimate(
    p_pickup_lat, p_pickup_lng,
    p_destination_lat, p_destination_lng, p_city
  );
  v_distance := greatest(
    .10,
    (v_estimate ->> 'distance_km')::numeric,
    coalesce(
      p_estimated_distance_km,
      (v_estimate ->> 'distance_km')::numeric
    )
  );
  v_duration := greatest(
    1,
    ceil((v_distance / 90.0) * 60.0)::integer,
    coalesce(
      p_estimated_duration_min,
      (v_estimate ->> 'duration_min')::integer
    )
  );
  v_quote := public.calculate_category_fare(
    v_category, v_distance, v_duration,
    p_pickup_lat, p_pickup_lng, p_city
  );

  insert into public.ride_requests(
    client_id, pickup_address, pickup_lat, pickup_lng, pickup_location,
    destination_address, destination_lat, destination_lng, destination_location,
    estimated_distance_km, estimated_duration_min, estimated_price,
    payment_method, payment_timing, payment_channel,
    payment_confirmation_mode, payment_terms_version,
    payment_status, payment_provider,
    vehicle_category, fare_snapshot, service_region_id, operation_snapshot,
    search_started_at, search_expires_at, search_radius_km, status
  ) values (
    v_user, p_pickup_address, p_pickup_lat, p_pickup_lng,
    st_setsrid(st_makepoint(p_pickup_lng, p_pickup_lat), 4326)::geography,
    p_destination_address, p_destination_lat, p_destination_lng,
    st_setsrid(
      st_makepoint(p_destination_lng, p_destination_lat), 4326
    )::geography,
    v_distance, v_duration, (v_quote ->> 'estimated_price')::numeric,
    v_method, v_timing, v_channel,
    case when v_channel = 'online' then 'gateway' else 'driver' end,
    2,
    case
      when v_channel = 'online' and v_timing = 'prepaid' then 'pending'
      when v_channel = 'online' then 'pending_postpaid'
      else 'pending_driver_confirmation'
    end,
    case when v_channel = 'online' then 'mercado_pago' else 'driver_physical' end,
    v_category, v_quote, v_region_id, v_config,
    case when v_requires_gateway_before_search then null else v_started end,
    case when v_requires_gateway_before_search then null else
      v_started + make_interval(
        mins => (v_config ->> 'search_timeout_minutes')::integer
      )
    end,
    (v_config ->> 'search_radius_km')::numeric,
    case
      when v_requires_gateway_before_search then 'awaiting_payment'
      else 'searching'
    end
  ) returning * into v_request;

  if not v_requires_gateway_before_search then
    v_offers := public.create_nearby_driver_offers(v_request.id, 12);
  end if;

  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'estimate', v_quote,
    'serviceability', v_service,
    'operation_config', v_config,
    'offers_count', coalesce(v_offers, 0),
    'requires_payment', v_requires_gateway_before_search,
    'payment_terms', jsonb_build_object(
      'method', v_method,
      'timing', v_timing,
      'channel', v_channel,
      'confirmation_mode',
        case when v_channel = 'online' then 'gateway' else 'driver' end
    )
  );
end;
$$;

grant execute on function public.request_ride_rpc(
  text, double precision, double precision, text, double precision,
  double precision, text, text, text, text, text, numeric, integer
) to authenticated;

-- Copia os termos e somente as instruções públicas do motorista para a corrida.
create or replace function public.copy_hybrid_payment_terms_to_ride()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.ride_requests;
  v_settings public.driver_payment_settings;
begin
  select * into v_request
  from public.ride_requests
  where id = new.ride_request_id;

  new.payment_method := v_request.payment_method;
  new.payment_timing := v_request.payment_timing;
  new.payment_channel := v_request.payment_channel;
  new.payment_confirmation_mode := v_request.payment_confirmation_mode;
  new.payment_terms_version := v_request.payment_terms_version;
  new.payment_status := v_request.payment_status;
  new.payment_provider := v_request.payment_provider;

  if v_request.payment_channel = 'physical' then
    select * into v_settings
    from public.driver_payment_settings
    where driver_id = new.driver_id;

    new.physical_payment_snapshot := jsonb_strip_nulls(jsonb_build_object(
      'method', v_request.payment_method,
      'pix_key', case
        when v_request.payment_method = 'pix' then v_settings.physical_pix_key
        else null
      end,
      'card_machine_label', case
        when v_request.payment_method = 'card' then v_settings.card_machine_label
        else null
      end,
      'instructions', case v_request.payment_method
        when 'pix' then 'Use a chave PIX exibida e mostre o comprovante ao motorista.'
        when 'card' then 'O pagamento sera feito na maquininha do motorista.'
        else 'Entregue o valor diretamente ao motorista.'
      end
    ));
  end if;
  return new;
end;
$$;

drop trigger if exists trg_00_copy_hybrid_payment_terms on public.rides;
create trigger trg_00_copy_hybrid_payment_terms
before insert on public.rides
for each row execute function public.copy_hybrid_payment_terms_to_ride();

-- Nenhuma chamada, RPC antiga ou cliente adulterado pode iniciar uma corrida
-- pré-paga sem confirmação financeira.
create or replace function public.enforce_prepaid_payment_before_start()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status = 'in_progress'
     and old.status is distinct from 'in_progress'
     and new.payment_timing = 'prepaid'
     and coalesce(new.payment_status, 'pending') <> 'paid' then
    raise exception 'Confirme o pagamento pre-pago antes de iniciar a corrida.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_enforce_prepaid_payment_before_start on public.rides;
create trigger trg_enforce_prepaid_payment_before_start
before update of status on public.rides
for each row execute function public.enforce_prepaid_payment_before_start();

-- Normaliza o financeiro após a finalização. O trigger roda depois do trigger
-- legado de preservação e impede que PIX/cartão físico virem Mercado Pago.
create or replace function public.normalize_hybrid_payment_on_finish()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_transaction public.payment_transactions;
begin
  if new.status = 'completed' and old.status is distinct from 'completed' then
    select * into v_transaction
    from public.payment_transactions
    where (ride_id = new.id or ride_request_id = new.ride_request_id)
      and status = 'approved'
      and payment_purpose = 'ride_fare'
    order by created_at desc
    limit 1;

    if found then
      new.payment_status := 'paid';
      new.payment_provider := v_transaction.provider;
      new.payment_reference := v_transaction.provider_payment_id;
      new.payment_confirmed_by := v_transaction.confirmed_by;
      new.payment_confirmed_at := coalesce(v_transaction.paid_at, now());
      new.paid_at := coalesce(v_transaction.paid_at, new.paid_at, now());
    elsif old.payment_channel = 'physical' then
      new.payment_status := 'pending_driver_confirmation';
      new.payment_provider := 'driver_physical';
      new.payment_reference := null;
      new.paid_at := null;
    else
      new.payment_status := 'pending_postpaid';
      new.payment_provider := 'mercado_pago';
      new.payment_reference := null;
      new.paid_at := null;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists zz_trg_normalize_hybrid_payment_on_finish on public.rides;
create trigger zz_trg_normalize_hybrid_payment_on_finish
before update of status, payment_status on public.rides
for each row execute function public.normalize_hybrid_payment_on_finish();

-- =====================================================
-- Confirmação física autenticada pelo motorista
-- =====================================================

create or replace function public.confirm_driver_payment_rpc(
  p_ride_id uuid,
  p_receipt_reference text default null,
  p_confirmation_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_driver public.drivers;
  v_ride public.rides;
  v_request public.ride_requests;
  v_transaction public.payment_transactions;
  v_reference text := nullif(trim(coalesce(p_receipt_reference, '')), '');
  v_note text := nullif(trim(coalesce(p_confirmation_note, '')), '');
  v_amount numeric(12,2);
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  select * into v_driver
  from public.drivers
  where user_id = v_user
  limit 1;
  if not found then raise exception 'Motorista nao encontrado.'; end if;

  select * into v_ride
  from public.rides
  where id = p_ride_id
  for update;
  if not found or v_ride.driver_id <> v_driver.id then
    raise exception 'Corrida invalida.';
  end if;
  if v_ride.payment_channel <> 'physical'
     or v_ride.payment_confirmation_mode <> 'driver' then
    raise exception 'Este pagamento nao pode ser confirmado manualmente.';
  end if;
  if v_ride.payment_timing = 'prepaid'
     and v_ride.status <> 'driver_arrived' then
    raise exception 'Confirme o pagamento pre-pago somente no embarque.';
  end if;
  if v_ride.payment_timing = 'postpaid'
     and v_ride.status <> 'completed' then
    raise exception 'Finalize a corrida antes de confirmar o pagamento.';
  end if;
  if v_ride.payment_method in ('pix', 'card')
     and length(coalesce(v_reference, '')) < 4 then
    raise exception 'Informe ao menos 4 caracteres do comprovante, TxID ou NSU.';
  end if;
  if length(coalesce(v_reference, '')) > 120
     or length(coalesce(v_note, '')) > 300 then
    raise exception 'Os dados da confirmacao excedem o tamanho permitido.';
  end if;

  if v_ride.payment_status = 'paid' then
    return jsonb_build_object('ride', to_jsonb(v_ride), 'duplicate', true);
  end if;

  select * into v_request
  from public.ride_requests
  where id = v_ride.ride_request_id
  for update;

  v_amount := case
    when v_ride.status = 'completed'
      then coalesce(v_ride.final_price, v_request.estimated_price)
    else coalesce(v_request.estimated_price, v_ride.final_price)
  end;
  if coalesce(v_amount, 0) <= 0 then
    raise exception 'Valor da corrida invalido para confirmacao.';
  end if;

  insert into public.payment_transactions(
    ride_id, ride_request_id, user_id, provider, method, status, amount,
    external_reference, idempotency_key, provider_payment_id, status_detail,
    payment_timing, payment_channel, confirmation_source, confirmed_by,
    receipt_reference, payment_purpose, raw_response, paid_at
  ) values (
    v_ride.id, v_ride.ride_request_id, v_ride.client_id,
    'driver_physical', v_ride.payment_method, 'approved', v_amount,
    'physical-' || v_ride.id::text,
    'physical-' || v_ride.id::text,
    'physical-' || v_ride.id::text,
    'Confirmado pelo motorista autenticado',
    v_ride.payment_timing, 'physical', 'driver', v_user,
    v_reference, 'ride_fare',
    jsonb_strip_nulls(jsonb_build_object(
      'receipt_reference', v_reference,
      'confirmation_note', v_note,
      'driver_id', v_driver.id,
      'confirmed_at', now()
    )),
    now()
  )
  on conflict (external_reference) do update
    set status = 'approved',
        status_detail = 'Confirmado pelo motorista autenticado',
        confirmed_by = v_user,
        receipt_reference = coalesce(excluded.receipt_reference, public.payment_transactions.receipt_reference),
        paid_at = coalesce(public.payment_transactions.paid_at, now()),
        updated_at = now()
  returning * into v_transaction;

  update public.rides
     set payment_status = 'paid',
         payment_provider = 'driver_physical',
         payment_reference = v_transaction.provider_payment_id,
         payment_confirmed_by = v_user,
         payment_confirmed_at = coalesce(payment_confirmed_at, now()),
         paid_at = coalesce(paid_at, now()),
         payment_error = null,
         updated_at = now()
   where id = v_ride.id
   returning * into v_ride;

  update public.ride_requests
     set payment_status = 'paid',
         payment_provider = 'driver_physical',
         payment_reference = v_transaction.provider_payment_id,
         payment_confirmed_by = v_user,
         payment_confirmed_at = coalesce(payment_confirmed_at, now()),
         paid_at = coalesce(paid_at, now()),
         payment_error = null,
         updated_at = now()
   where id = v_ride.ride_request_id
   returning * into v_request;

  insert into public.ride_status_events(
    ride_id, ride_request_id, actor_user_id, actor_role,
    previous_status, new_status, metadata
  ) values (
    v_ride.id, v_ride.ride_request_id, v_user, 'driver',
    v_ride.status, 'payment_confirmed',
    jsonb_build_object(
      'method', v_ride.payment_method,
      'timing', v_ride.payment_timing,
      'channel', v_ride.payment_channel,
      'transaction_id', v_transaction.id,
      'receipt_reference_present', v_reference is not null
    )
  );

  return jsonb_build_object(
    'ride', to_jsonb(v_ride),
    'ride_request', to_jsonb(v_request),
    'transaction', to_jsonb(v_transaction) - 'raw_response'
  );
end;
$$;

revoke all on function public.confirm_driver_payment_rpc(uuid, text, text) from public;
grant execute on function public.confirm_driver_payment_rpc(uuid, text, text)
  to authenticated;

-- O motorista recupera uma corrida concluída ainda aguardando confirmação
-- física, inclusive após fechar/reabrir o app.
create or replace function public.get_driver_active_ride_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_driver public.drivers;
  v_ride public.rides;
  v_client public.profiles;
  v_vehicle public.vehicles;
  v_offer public.ride_offers;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  select * into v_driver
  from public.drivers
  where user_id = v_user
  limit 1;
  if not found then
    return jsonb_build_object(
      'driver', null, 'ride', null, 'client', null,
      'vehicle', null, 'offer', null
    );
  end if;

  select * into v_ride
  from public.rides
  where driver_id = v_driver.id
    and (
      status in ('accepted', 'driver_arriving', 'driver_arrived', 'in_progress')
      or (
        status = 'completed'
        and payment_channel = 'physical'
        and coalesce(payment_status, 'pending') <> 'paid'
      )
    )
  order by
    case when status = 'completed' then 1 else 0 end,
    created_at desc
  limit 1;

  if v_ride.client_id is not null then
    select * into v_client from public.profiles where id = v_ride.client_id;
  end if;
  if v_ride.vehicle_id is not null then
    select * into v_vehicle from public.vehicles where id = v_ride.vehicle_id;
  end if;
  select * into v_offer
  from public.ride_offers
  where driver_id = v_driver.id and status = 'pending'
  order by sent_at desc
  limit 1;

  return jsonb_build_object(
    'driver', to_jsonb(v_driver),
    'ride', case
      when v_ride.id is null then null
      else to_jsonb(v_ride) - 'boarding_code'
    end,
    'client', case when v_client.id is null then null else to_jsonb(v_client) end,
    'vehicle', case when v_vehicle.id is null then null else to_jsonb(v_vehicle) end,
    'offer', case when v_offer.id is null then null else to_jsonb(v_offer) end
  );
end;
$$;

grant execute on function public.get_driver_active_ride_rpc() to authenticated;

-- Detalhe financeiro completo para que o cliente saiba quando pagar no app,
-- na maquininha, no QR do motorista ou em dinheiro.
create or replace function public.get_ride_payment_rpc(p_ride_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_driver_id uuid;
  v_ride public.rides;
  v_request public.ride_requests;
  v_transaction public.payment_transactions;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  select id into v_driver_id
  from public.drivers where user_id = v_user limit 1;
  select * into v_ride from public.rides where id = p_ride_id;
  if not found then raise exception 'Corrida nao encontrada.'; end if;
  if not (
    public.is_admin()
    or v_ride.client_id = v_user
    or v_ride.driver_id = v_driver_id
  ) then
    raise exception 'Sem permissao para consultar este pagamento.';
  end if;
  select * into v_request
  from public.ride_requests where id = v_ride.ride_request_id;
  select * into v_transaction
  from public.payment_transactions
  where ride_id = p_ride_id
  order by created_at desc
  limit 1;

  return jsonb_build_object(
    'ride', to_jsonb(v_ride),
    'ride_request', to_jsonb(v_request),
    'transaction', case
      when v_transaction.id is null then null
      else to_jsonb(v_transaction) - 'raw_response'
    end
  );
end;
$$;

grant execute on function public.get_ride_payment_rpc(uuid) to authenticated;

do $$
begin
  begin
    alter publication supabase_realtime
      add table public.driver_payment_capabilities;
  exception when duplicate_object then null; when undefined_object then null;
  end;
end
$$;

notify pgrst, 'reload schema';
