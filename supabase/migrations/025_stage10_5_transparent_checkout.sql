-- Rider X - Etapa 10.5
-- Checkout Transparente: PIX no app, cartoes tokenizados e conciliacao segura.

create table if not exists public.payment_provider_customers (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  provider text not null default 'mercado_pago',
  provider_customer_id text not null unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.payment_provider_customers enable row level security;

-- Somente Edge Functions com service role acessam o identificador do cliente
-- no provedor. O app recebe apenas cartoes sanitizados via Edge Function.
revoke all on table public.payment_provider_customers from anon, authenticated;

drop policy if exists "payment_methods_own" on public.payment_methods;
drop policy if exists payment_methods_own_select
  on public.payment_methods;
create policy payment_methods_own_select
on public.payment_methods for select
to authenticated
using (user_id = auth.uid() or public.is_admin());

revoke insert, update, delete on table public.payment_methods
  from anon, authenticated;

alter table public.payment_transactions
  add column if not exists pix_qr_code text,
  add column if not exists pix_qr_code_base64 text,
  add column if not exists payment_url text,
  add column if not exists provider_card_id text;

-- Remove apenas os antigos "cartoes" de demonstracao, que nunca continham
-- token nem referencia valida no provedor.
delete from public.payment_methods
where type = 'card'
  and (external_id is null or coalesce(provider, 'simulated') = 'simulated');

create unique index if not exists uq_payment_methods_provider_card
  on public.payment_methods(user_id, provider, external_id);

-- Impede que o Cliente crie um "cartao salvo" ficticio pela RPC antiga.
-- Cartoes reais sao cadastrados exclusivamente pela Edge Function, depois
-- da tokenizacao feita diretamente pelo SDK do Mercado Pago.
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
    raise exception 'Usuario nao autenticado.';
  end if;
  if v_type not in ('cash', 'pix') then
    raise exception 'Cartoes devem ser adicionados pelo formulario seguro.';
  end if;
  if p_is_default then
    update public.payment_methods
       set is_default = false
     where user_id = v_user_id;
  end if;
  insert into public.payment_methods(
    user_id, type, label, is_default, provider, metadata
  )
  values (
    v_user_id,
    v_type,
    coalesce(nullif(trim(p_label), ''), upper(v_type)),
    coalesce(p_is_default, false),
    case when v_type = 'pix' then 'mercado_pago' else 'physical' end,
    '{}'::jsonb
  )
  returning * into v_method;
  return jsonb_build_object(
    'payment_method',
    to_jsonb(v_method) - 'external_id'
  );
end;
$$;

revoke all on function public.upsert_payment_method_rpc(text, text, boolean)
  from public;
grant execute on function public.upsert_payment_method_rpc(text, text, boolean)
  to authenticated;

-- Retorna somente metadados exibiveis. Nenhum token, PAN ou CVV e persistido.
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
    raise exception 'Usuario nao autenticado.';
  end if;
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', pm.id,
        'type', pm.type,
        'label', pm.label,
        'is_default', pm.is_default,
        'provider', pm.provider,
        'brand', pm.metadata ->> 'brand',
        'last_four_digits', pm.metadata ->> 'last_four_digits',
        'expiration_month', pm.metadata ->> 'expiration_month',
        'expiration_year', pm.metadata ->> 'expiration_year',
        'created_at', pm.created_at
      )
      order by pm.is_default desc, pm.created_at desc
    ),
    '[]'::jsonb
  )
  into v_items
  from public.payment_methods pm
  where pm.user_id = v_user_id;
  return jsonb_build_object('items', v_items);
end;
$$;

revoke all on function public.list_my_payment_methods_rpc() from public;
grant execute on function public.list_my_payment_methods_rpc()
  to authenticated;

-- Evita expor raw_response e dados internos do provedor ao Cliente.
create or replace function public.get_request_payment_rpc(
  p_ride_request_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_request public.ride_requests;
  v_ride public.rides;
  v_transaction public.payment_transactions;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  select * into v_request
  from public.ride_requests
  where id = p_ride_request_id;
  if not found then raise exception 'Solicitacao nao encontrada.'; end if;
  if not (public.is_admin() or v_request.client_id = v_user) then
    raise exception 'Sem permissao para consultar este pagamento.';
  end if;
  select * into v_ride
  from public.rides
  where ride_request_id = v_request.id
  limit 1;
  select * into v_transaction
  from public.payment_transactions
  where ride_request_id = v_request.id
  order by created_at desc
  limit 1;
  return jsonb_build_object(
    'ride_request', to_jsonb(v_request),
    'ride', case
      when v_ride.id is null then null
      else to_jsonb(v_ride)
    end,
    'transaction', case
      when v_transaction.id is null then null
      else to_jsonb(v_transaction)
        - 'raw_response'
        - 'idempotency_key'
        - 'external_reference'
    end
  );
end;
$$;

revoke all on function public.get_request_payment_rpc(uuid) from public;
grant execute on function public.get_request_payment_rpc(uuid)
  to authenticated;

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
     or ride_request_id = v_ride.ride_request_id
  order by created_at desc
  limit 1;
  return jsonb_build_object(
    'ride', to_jsonb(v_ride),
    'ride_request', to_jsonb(v_request),
    'transaction', case
      when v_transaction.id is null then null
      else to_jsonb(v_transaction)
        - 'raw_response'
        - 'idempotency_key'
        - 'external_reference'
    end
  );
end;
$$;

revoke all on function public.get_ride_payment_rpc(uuid) from public;
grant execute on function public.get_ride_payment_rpc(uuid)
  to authenticated;

notify pgrst, 'reload schema';
