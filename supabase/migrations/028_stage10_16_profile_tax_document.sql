-- Rider X — Hotfix 10.16
-- CPF/CNPJ validado no perfil, imutável após o primeiro cadastro e reutilizado
-- pelo backend de pagamentos.

alter table public.profiles
  add column if not exists tax_document text,
  add column if not exists tax_document_type text;

create or replace function public.normalize_tax_document(p_value text)
returns text
language sql
immutable
as $$
  select regexp_replace(coalesce(p_value, ''), '[^0-9]', '', 'g');
$$;

create or replace function public.is_valid_cpf(p_value text)
returns boolean
language plpgsql
immutable
as $$
declare
  v text := public.normalize_tax_document(p_value);
  v_sum integer;
  v_digit integer;
  i integer;
begin
  if length(v) <> 11 or v = repeat(substring(v from 1 for 1), 11) then
    return false;
  end if;

  v_sum := 0;
  for i in 1..9 loop
    v_sum := v_sum + substring(v from i for 1)::integer * (11 - i);
  end loop;
  v_digit := (v_sum * 10) % 11;
  if v_digit = 10 then v_digit := 0; end if;
  if v_digit <> substring(v from 10 for 1)::integer then return false; end if;

  v_sum := 0;
  for i in 1..10 loop
    v_sum := v_sum + substring(v from i for 1)::integer * (12 - i);
  end loop;
  v_digit := (v_sum * 10) % 11;
  if v_digit = 10 then v_digit := 0; end if;
  return v_digit = substring(v from 11 for 1)::integer;
end;
$$;

create or replace function public.is_valid_cnpj(p_value text)
returns boolean
language plpgsql
immutable
as $$
declare
  v text := public.normalize_tax_document(p_value);
  v_weights_1 integer[] := array[5,4,3,2,9,8,7,6,5,4,3,2];
  v_weights_2 integer[] := array[6,5,4,3,2,9,8,7,6,5,4,3,2];
  v_sum integer;
  v_digit integer;
  i integer;
begin
  if length(v) <> 14 or v = repeat(substring(v from 1 for 1), 14) then
    return false;
  end if;

  v_sum := 0;
  for i in 1..12 loop
    v_sum := v_sum + substring(v from i for 1)::integer * v_weights_1[i];
  end loop;
  v_digit := case when v_sum % 11 < 2 then 0 else 11 - (v_sum % 11) end;
  if v_digit <> substring(v from 13 for 1)::integer then return false; end if;

  v_sum := 0;
  for i in 1..13 loop
    v_sum := v_sum + substring(v from i for 1)::integer * v_weights_2[i];
  end loop;
  v_digit := case when v_sum % 11 < 2 then 0 else 11 - (v_sum % 11) end;
  return v_digit = substring(v from 14 for 1)::integer;
end;
$$;

create or replace function public.is_valid_tax_document(p_value text)
returns boolean
language sql
immutable
as $$
  select case length(public.normalize_tax_document(p_value))
    when 11 then public.is_valid_cpf(p_value)
    when 14 then public.is_valid_cnpj(p_value)
    else false
  end;
$$;

create or replace function public.protect_profile_tax_document()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_document text := nullif(public.normalize_tax_document(new.tax_document), '');
begin
  if tg_op = 'INSERT'
     and coalesce(new.role, 'client') = 'client'
     and v_document is null then
    raise exception 'CPF ou CNPJ é obrigatório para clientes.' using errcode = '23502';
  end if;

  if v_document is not null and not public.is_valid_tax_document(v_document) then
    raise exception 'CPF ou CNPJ inválido.' using errcode = '22023';
  end if;

  if tg_op = 'UPDATE'
     and nullif(old.tax_document, '') is not null
     and v_document is distinct from old.tax_document
     and coalesce(auth.jwt() ->> 'role', '') <> 'service_role'
     and not public.is_admin() then
    raise exception 'O CPF/CNPJ do perfil não pode ser alterado.' using errcode = '42501';
  end if;

  new.tax_document := v_document;
  new.tax_document_type := case length(coalesce(v_document, ''))
    when 11 then 'CPF'
    when 14 then 'CNPJ'
    else null
  end;
  return new;
end;
$$;

drop trigger if exists trg_protect_profile_tax_document on public.profiles;
drop trigger if exists trg_protect_profile_tax_document_insert on public.profiles;
drop trigger if exists trg_protect_profile_tax_document_update on public.profiles;

create trigger trg_protect_profile_tax_document_insert
before insert on public.profiles
for each row execute function public.protect_profile_tax_document();

create trigger trg_protect_profile_tax_document_update
before update of tax_document, tax_document_type on public.profiles
for each row execute function public.protect_profile_tax_document();

alter table public.profiles
  drop constraint if exists profiles_tax_document_valid;
alter table public.profiles
  add constraint profiles_tax_document_valid
  check (tax_document is null or public.is_valid_tax_document(tax_document));

alter table public.profiles
  drop constraint if exists profiles_tax_document_type_valid;
alter table public.profiles
  add constraint profiles_tax_document_type_valid
  check (tax_document_type is null or tax_document_type in ('CPF', 'CNPJ'));

create unique index if not exists uq_profiles_tax_document
  on public.profiles(tax_document)
  where tax_document is not null;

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

-- Mantém a criação automática do perfil e passa a copiar o documento enviado
-- pelo cadastro do app Cliente.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := coalesce(new.raw_user_meta_data ->> 'role', 'client');
  v_document text := nullif(
    public.normalize_tax_document(new.raw_user_meta_data ->> 'tax_document'),
    ''
  );
begin
  if v_role = 'client' and v_document is null then
    raise exception 'CPF ou CNPJ é obrigatório para clientes.' using errcode = '23502';
  end if;
  if v_document is not null and not public.is_valid_tax_document(v_document) then
    raise exception 'CPF ou CNPJ inválido.' using errcode = '22023';
  end if;

  insert into public.profiles (
    id,
    name,
    phone,
    tax_document,
    tax_document_type,
    role,
    status
  )
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'name', ''),
    coalesce(new.raw_user_meta_data ->> 'phone', ''),
    v_document,
    case length(coalesce(v_document, ''))
      when 11 then 'CPF'
      when 14 then 'CNPJ'
      else null
    end,
    v_role,
    'active'
  )
  on conflict (id) do nothing;

  return new;
end;
$$;

comment on column public.profiles.tax_document is
  'CPF/CNPJ normalizado, validado e imutável após o primeiro cadastro.';
comment on column public.profiles.tax_document_type is
  'Tipo derivado automaticamente: CPF ou CNPJ.';
