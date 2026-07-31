-- Etapa 10.4
-- Pagamento online existe somente no pré-pagamento.
-- Pós-pagamento deve ser físico e confirmado pelo motorista.

update public.driver_payment_capabilities
set enabled = false,
    updated_at = now()
where payment_timing = 'postpaid'
  and payment_channel = 'online'
  and enabled = true;

create or replace function public.reject_postpaid_online_ride_insert()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.payment_timing = 'postpaid'
     and new.payment_channel = 'online' then
    raise exception
      'Pagamento online esta disponivel somente no pre-pagamento.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_reject_postpaid_online_request
  on public.ride_requests;
create trigger trg_reject_postpaid_online_request
before insert on public.ride_requests
for each row execute function public.reject_postpaid_online_ride_insert();

drop trigger if exists trg_reject_postpaid_online_ride
  on public.rides;
create trigger trg_reject_postpaid_online_ride
before insert on public.rides
for each row execute function public.reject_postpaid_online_ride_insert();

create or replace function public.reject_postpaid_online_driver_capability()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.enabled
     and new.payment_timing = 'postpaid'
     and new.payment_channel = 'online' then
    raise exception
      'Pagamento online esta disponivel somente no pre-pagamento.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_reject_postpaid_online_driver_capability
  on public.driver_payment_capabilities;
create trigger trg_reject_postpaid_online_driver_capability
before insert or update on public.driver_payment_capabilities
for each row
execute function public.reject_postpaid_online_driver_capability();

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
  select
    not (
      lower(trim(p_timing)) = 'postpaid'
      and lower(trim(p_channel)) = 'online'
    )
    and exists (
      select 1
      from public.driver_payment_capabilities c
      where c.driver_id = p_driver_id
        and c.method = lower(trim(p_method))
        and c.payment_timing = lower(trim(p_timing))
        and c.payment_channel = lower(trim(p_channel))
        and c.enabled
    );
$$;

revoke all on function public.driver_accepts_payment_option(
  uuid, text, text, text
) from public;
grant execute on function public.driver_accepts_payment_option(
  uuid, text, text, text
) to service_role;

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
  if not found then
    raise exception 'Cadastro de motorista nao encontrado.';
  end if;

  insert into public.driver_payment_settings(driver_id)
  values (v_driver.id)
  on conflict (driver_id) do nothing;

  select * into v_settings
  from public.driver_payment_settings
  where driver_id = v_driver.id;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'method', option.method,
        'payment_timing', option.payment_timing,
        'payment_channel', option.payment_channel,
        'enabled', coalesce(c.enabled, false)
      )
      order by option.sort_order
    ),
    '[]'::jsonb
  )
  into v_items
  from (
    values
      ('pix',  'prepaid',  'online',   1),
      ('pix',  'prepaid',  'physical', 2),
      ('pix',  'postpaid', 'physical', 3),
      ('card', 'prepaid',  'online',   4),
      ('card', 'prepaid',  'physical', 5),
      ('card', 'postpaid', 'physical', 6),
      ('cash', 'prepaid',  'physical', 7),
      ('cash', 'postpaid', 'physical', 8)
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

revoke all on function public.get_driver_payment_capabilities_rpc()
  from public;
grant execute on function public.get_driver_payment_capabilities_rpc()
  to authenticated;

notify pgrst, 'reload schema';

