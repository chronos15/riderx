-- Rider X - Hotfix 10.46.4
-- Sincroniza CPF/CNPJ do motorista entre profiles e drivers e oferece uma RPC
-- transacional para atualização dos dados pessoais usados pela carteira digital.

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

-- Corrige cadastros legados em que o app Driver gravou o documento somente em
-- drivers.document_number. Documentos inválidos ou duplicados permanecem sem
-- backfill e serão sinalizados pela interface para correção manual.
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
        and other.tax_document = public.normalize_tax_document(d.document_number)
   );

comment on function public.update_my_driver_personal_data_rpc(text, text, text, date) is
  'Atualiza dados pessoais do motorista e mantém CPF/CNPJ sincronizado entre profiles e drivers.';
