-- Rider X - Hotfix 10.46.5
-- Corrige dois bloqueios financeiros:
-- 1) CPF/CNPJ do mesmo titular em contas Cliente e Motorista distintas.
-- 2) external_reference legado obrigatório nas transações Pix Asaas.

begin;

-- A mesma pessoa pode possuir uma conta Cliente e outra Motorista. Mantemos a
-- unicidade dentro de cada perfil operacional, evitando duplicidade entre duas
-- contas Cliente ou entre duas contas Motorista.
drop index if exists public.uq_profiles_tax_document;
create unique index uq_profiles_tax_document
  on public.profiles(role, tax_document)
  where tax_document is not null;

create or replace function public.update_my_driver_personal_data_rpc(
  p_name text,
  p_phone text,
  p_document text,
  p_birth_date date default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_document text := public.normalize_tax_document(p_document);
  v_profile public.profiles;
  v_driver public.drivers;
begin
  if v_user_id is null then
    raise exception 'Sessão expirada. Entre novamente.' using errcode = '42501';
  end if;

  if nullif(trim(coalesce(p_name, '')), '') is null then
    raise exception 'Informe o nome completo.' using errcode = '22023';
  end if;

  if nullif(trim(coalesce(p_phone, '')), '') is null then
    raise exception 'Informe o telefone.' using errcode = '22023';
  end if;

  if not public.is_valid_tax_document(v_document) then
    raise exception 'Informe um CPF ou CNPJ válido.' using errcode = '22023';
  end if;

  select * into v_profile
  from public.profiles
  where id = v_user_id
  for update;

  if v_profile.id is null then
    raise exception 'Perfil não encontrado.' using errcode = 'P0002';
  end if;

  if v_profile.role <> 'driver' then
    raise exception 'A conta atual não é de motorista.' using errcode = '42501';
  end if;

  if exists (
    select 1
    from public.profiles other
    where other.id <> v_user_id
      and other.role = 'driver'
      and other.tax_document = v_document
  ) then
    raise exception 'Este CPF/CNPJ já está vinculado a outra conta de motorista.'
      using errcode = '23505';
  end if;

  if nullif(v_profile.tax_document, '') is not null
     and v_profile.tax_document is distinct from v_document then
    raise exception 'O CPF/CNPJ já foi validado e não pode ser alterado.' using errcode = '42501';
  end if;

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  for update;

  if v_driver.id is null then
    raise exception 'Cadastro de motorista não encontrado.' using errcode = 'P0002';
  end if;

  update public.profiles
     set name = trim(p_name),
         phone = trim(p_phone),
         tax_document = coalesce(nullif(v_profile.tax_document, ''), v_document),
         updated_at = now()
   where id = v_user_id
   returning * into v_profile;

  update public.drivers
     set document_number = v_document,
         birth_date = p_birth_date,
         updated_at = now()
   where id = v_driver.id
   returning * into v_driver;

  return jsonb_build_object(
    'profile', to_jsonb(v_profile),
    'driver', to_jsonb(v_driver),
    'tax_document', v_profile.tax_document,
    'tax_document_type', v_profile.tax_document_type
  );
end;
$$;

revoke all on function public.update_my_driver_personal_data_rpc(text, text, text, date) from public;
grant execute on function public.update_my_driver_personal_data_rpc(text, text, text, date) to authenticated;

create or replace function public.set_my_tax_document_rpc(p_document text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_document text := public.normalize_tax_document(p_document);
  v_profile public.profiles;
begin
  if v_user_id is null then
    raise exception 'Sessão expirada. Entre novamente.' using errcode = '42501';
  end if;
  if not public.is_valid_tax_document(v_document) then
    raise exception 'CPF ou CNPJ inválido.' using errcode = '22023';
  end if;

  select * into v_profile
  from public.profiles
  where id = v_user_id
  for update;

  if v_profile.id is null then
    raise exception 'Perfil não encontrado.' using errcode = 'P0002';
  end if;

  if exists (
    select 1
    from public.profiles other
    where other.id <> v_user_id
      and other.role = v_profile.role
      and other.tax_document = v_document
  ) then
    raise exception 'Este CPF/CNPJ já está vinculado a outra conta do mesmo tipo.'
      using errcode = '23505';
  end if;

  if nullif(v_profile.tax_document, '') is not null then
    if v_profile.tax_document = v_document then
      return jsonb_build_object(
        'tax_document', v_profile.tax_document,
        'tax_document_type', v_profile.tax_document_type,
        'unchanged', true
      );
    end if;
    raise exception 'O CPF/CNPJ já foi cadastrado e não pode ser alterado.' using errcode = '42501';
  end if;

  update public.profiles
  set tax_document = v_document,
      updated_at = now()
  where id = v_user_id
  returning * into v_profile;

  return jsonb_build_object(
    'tax_document', v_profile.tax_document,
    'tax_document_type', v_profile.tax_document_type,
    'unchanged', false
  );
end;
$$;

revoke all on function public.set_my_tax_document_rpc(text) from public;
grant execute on function public.set_my_tax_document_rpc(text) to authenticated;

-- Harmoniza a referência antiga obrigatória com a referência específica do
-- gateway. Isso protege tanto o código novo quanto integrações legadas.
create or replace function public.ensure_payment_transaction_references()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_reference text;
begin
  v_reference := coalesce(
    nullif(btrim(new.external_reference), ''),
    nullif(btrim(new.provider_external_reference), '')
  );

  if v_reference is null then
    v_reference := case
      when new.route_change_id is not null then 'route-change:' || new.route_change_id::text
      when new.ride_request_id is not null then 'ride-request:' || new.ride_request_id::text
      when new.ride_id is not null then 'ride:' || new.ride_id::text
      else 'payment:' || new.id::text
    end;
  end if;

  new.external_reference := v_reference;
  new.provider_external_reference := coalesce(
    nullif(btrim(new.provider_external_reference), ''),
    v_reference
  );
  new.idempotency_key := coalesce(
    nullif(btrim(new.idempotency_key), ''),
    coalesce(nullif(btrim(new.provider), ''), 'payment') || ':' || v_reference
  );

  return new;
end;
$$;

drop trigger if exists trg_payment_transaction_references_insert on public.payment_transactions;
create trigger trg_payment_transaction_references_insert
before insert on public.payment_transactions
for each row execute function public.ensure_payment_transaction_references();

drop trigger if exists trg_payment_transaction_references_update on public.payment_transactions;
create trigger trg_payment_transaction_references_update
before update of external_reference, provider_external_reference, idempotency_key
on public.payment_transactions
for each row execute function public.ensure_payment_transaction_references();

update public.payment_transactions
set provider_external_reference = external_reference,
    updated_at = now()
where provider_external_reference is null
  and external_reference is not null;

-- Backfill do documento do motorista após a alteração de escopo da unicidade.
update public.profiles p
   set tax_document = public.normalize_tax_document(d.document_number),
       updated_at = now()
  from public.drivers d
 where d.user_id = p.id
   and p.role = 'driver'
   and nullif(p.tax_document, '') is null
   and public.is_valid_tax_document(d.document_number)
   and not exists (
     select 1
       from public.profiles other
      where other.id <> p.id
        and other.role = 'driver'
        and other.tax_document = public.normalize_tax_document(d.document_number)
   );

comment on index public.uq_profiles_tax_document is
  'CPF/CNPJ único dentro do mesmo papel; permite a mesma pessoa em contas Cliente e Motorista.';
comment on function public.ensure_payment_transaction_references() is
  'Mantém external_reference legado e provider_external_reference sempre preenchidos e coerentes.';

commit;
