-- Rider X - Hotfix 10.11
-- Gestão da Carteira: exclusão, método padrão e remoção de duplicidades.

-- Mantém somente um PIX e um Dinheiro por usuário. Cartões continuam
-- identificados individualmente pelo external_id do provedor.
with ranked_builtin as (
  select
    id,
    row_number() over (
      partition by user_id, type
      order by is_default desc, created_at desc, id desc
    ) as position
  from public.payment_methods
  where type in ('pix', 'cash')
)
delete from public.payment_methods pm
using ranked_builtin ranked
where pm.id = ranked.id
  and ranked.position > 1;

-- Corrige bases antigas que possuíam mais de um método padrão ou nenhum
-- padrão, mantendo o método padrão mais recente de cada usuário.
with ranked_defaults as (
  select
    id,
    row_number() over (
      partition by user_id
      order by is_default desc, created_at desc, id desc
    ) as position
  from public.payment_methods
)
update public.payment_methods pm
set is_default = ranked.position = 1
from ranked_defaults ranked
where pm.id = ranked.id
  and pm.is_default is distinct from (ranked.position = 1);

create unique index if not exists uq_payment_methods_builtin_type
  on public.payment_methods(user_id, type)
  where type in ('pix', 'cash');

create unique index if not exists uq_payment_methods_single_default
  on public.payment_methods(user_id)
  where is_default;

-- O nome histórico foi mantido por compatibilidade, mas agora a operação é
-- realmente um upsert para PIX e Dinheiro e não cria linhas duplicadas.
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
  v_make_default boolean;
begin
  if v_user_id is null then
    raise exception 'Usuario nao autenticado.';
  end if;

  if v_type not in ('cash', 'pix') then
    raise exception 'Cartoes devem ser adicionados pelo formulario seguro.';
  end if;

  select coalesce(p_is_default, false) or not exists (
    select 1
    from public.payment_methods
    where user_id = v_user_id
      and is_default
  )
  into v_make_default;

  if v_make_default then
    update public.payment_methods
       set is_default = false
     where user_id = v_user_id;
  end if;

  insert into public.payment_methods as existing(
    user_id,
    type,
    label,
    is_default,
    provider,
    metadata
  )
  values (
    v_user_id,
    v_type,
    coalesce(nullif(trim(p_label), ''), upper(v_type)),
    v_make_default,
    case when v_type = 'pix' then 'mercado_pago' else 'physical' end,
    '{}'::jsonb
  )
  on conflict (user_id, type)
    where type in ('pix', 'cash')
  do update set
    label = excluded.label,
    provider = excluded.provider,
    is_default = case
      when excluded.is_default then true
      else existing.is_default
    end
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

create or replace function public.set_default_payment_method_rpc(
  p_payment_method_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_method public.payment_methods;
begin
  if v_user_id is null then
    raise exception 'Usuario nao autenticado.';
  end if;

  select *
    into v_method
    from public.payment_methods
   where id = p_payment_method_id
     and user_id = v_user_id;

  if not found then
    raise exception 'Forma de pagamento nao encontrada.';
  end if;

  update public.payment_methods
     set is_default = false
   where user_id = v_user_id
     and is_default;

  update public.payment_methods
     set is_default = true
   where id = v_method.id
     and user_id = v_user_id
  returning * into v_method;

  return jsonb_build_object(
    'payment_method',
    to_jsonb(v_method) - 'external_id'
  );
end;
$$;

revoke all on function public.set_default_payment_method_rpc(uuid)
  from public;
grant execute on function public.set_default_payment_method_rpc(uuid)
  to authenticated;

-- Operação interna usada pela Edge Function após salvar um cartão. A troca do
-- padrão ocorre em uma única transação no banco.
create or replace function public.set_default_payment_method_for_user_rpc(
  p_user_id uuid,
  p_payment_method_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_method public.payment_methods;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Operacao permitida somente ao backend.';
  end if;

  select *
    into v_method
    from public.payment_methods
   where id = p_payment_method_id
     and user_id = p_user_id
   for update;

  if not found then
    raise exception 'Forma de pagamento nao encontrada.';
  end if;

  update public.payment_methods
     set is_default = false
   where user_id = p_user_id
     and is_default
     and id <> v_method.id;

  update public.payment_methods
     set is_default = true
   where id = v_method.id
     and user_id = p_user_id
  returning * into v_method;

  return jsonb_build_object(
    'payment_method',
    to_jsonb(v_method) - 'external_id'
  );
end;
$$;

revoke all on function public.set_default_payment_method_for_user_rpc(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.set_default_payment_method_for_user_rpc(uuid, uuid)
  to service_role;

-- A remoção local e a escolha do próximo padrão também são atômicas. A Edge
-- Function chama esta RPC somente depois de remover o cartão no provedor.
create or replace function public.delete_payment_method_local_rpc(
  p_user_id uuid,
  p_payment_method_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_method public.payment_methods;
  v_fallback public.payment_methods;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Operacao permitida somente ao backend.';
  end if;

  select *
    into v_method
    from public.payment_methods
   where id = p_payment_method_id
     and user_id = p_user_id
   for update;

  if not found then
    raise exception 'Forma de pagamento nao encontrada.';
  end if;

  delete from public.payment_methods
   where id = v_method.id
     and user_id = p_user_id;

  if v_method.is_default then
    select *
      into v_fallback
      from public.payment_methods
     where user_id = p_user_id
     order by created_at desc, id desc
     limit 1
     for update;

    if found then
      update public.payment_methods
         set is_default = true
       where id = v_fallback.id
      returning * into v_fallback;
    end if;
  end if;

  return jsonb_build_object(
    'deleted', true,
    'deleted_id', v_method.id,
    'deleted_was_default', v_method.is_default,
    'default_payment_method', case
      when v_fallback.id is null then null
      else to_jsonb(v_fallback) - 'external_id'
    end
  );
end;
$$;

revoke all on function public.delete_payment_method_local_rpc(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.delete_payment_method_local_rpc(uuid, uuid)
  to service_role;
