-- Rider X — Etapa 10.41
-- Hardening de segurança compatível com os fluxos atuais.
-- Objetivos:
-- 1) impedir promoção de conta comum para admin;
-- 2) impedir autoaprovação de motorista, veículo e documento;
-- 3) preservar atualizações legítimas dos apps e das RPCs existentes;
-- 4) manter o modo de teste somente quando habilitado explicitamente no painel.

-- =====================================================
-- Contexto confiável
-- =====================================================

create or replace function public.is_trusted_write_context()
returns boolean
language sql
stable
set search_path = public
as $$
  select
    current_user in ('postgres', 'supabase_admin', 'service_role', 'supabase_auth_admin')
    or coalesce(auth.role(), '') = 'service_role'
    or public.is_admin();
$$;

revoke all on function public.is_trusted_write_context() from public;
grant execute on function public.is_trusted_write_context() to authenticated, service_role;

-- =====================================================
-- Cadastro: nunca aceitar role=admin vindo dos metadados do signup
-- =====================================================

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_requested_role text := lower(coalesce(new.raw_user_meta_data ->> 'role', 'client'));
  v_app_role text := lower(coalesce(new.raw_app_meta_data ->> 'platform_role', ''));
  -- app_metadata só pode ser definida por um contexto administrativo. A role
  -- enviada pelo próprio signup continua limitada a client/driver.
  v_role text := case
    when v_app_role = 'admin' then 'admin'
    when v_requested_role = 'driver' then 'driver'
    else 'client'
  end;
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

-- Mantém a conversão cliente -> motorista somente pela RPC oficial e impede
-- que uma conta administrativa seja rebaixada acidentalmente pelo app Driver.
create or replace function public.ensure_driver_profile_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user auth.users;
  v_profile public.profiles;
  v_driver public.drivers;
begin
  select * into v_user from auth.users where id = auth.uid();
  if v_user.id is null then
    raise exception 'Usuário não autenticado.' using errcode = '42501';
  end if;

  select * into v_profile
  from public.profiles
  where id = v_user.id
  for update;

  if v_profile.id is null then
    insert into public.profiles (id, name, phone, role, status)
    values (
      v_user.id,
      coalesce(v_user.raw_user_meta_data ->> 'name', split_part(coalesce(v_user.email, ''), '@', 1)),
      coalesce(v_user.raw_user_meta_data ->> 'phone', ''),
      'driver',
      'active'
    )
    returning * into v_profile;
  elsif v_profile.role = 'admin' then
    raise exception 'Uma conta administrativa não pode ser convertida em motorista.' using errcode = '42501';
  elsif v_profile.role <> 'driver' then
    update public.profiles
       set role = 'driver', updated_at = now()
     where id = v_user.id
     returning * into v_profile;
  end if;

  insert into public.drivers (user_id, approval_status, is_online)
  values (v_user.id, 'pending', false)
  on conflict (user_id) do update
    set user_id = excluded.user_id
  returning * into v_driver;

  return jsonb_build_object(
    'profile', to_jsonb(v_profile),
    'driver', to_jsonb(v_driver)
  );
end;
$$;

revoke all on function public.ensure_driver_profile_rpc() from public;
grant execute on function public.ensure_driver_profile_rpc() to authenticated;

-- =====================================================
-- Proteção de colunas sensíveis
-- =====================================================

create or replace function public.protect_profile_sensitive_fields()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if public.is_trusted_write_context() then
    return new;
  end if;

  if new.id is distinct from old.id
     or new.role is distinct from old.role
     or new.status is distinct from old.status
     or new.created_at is distinct from old.created_at
     or new.tax_document is distinct from old.tax_document
     or new.tax_document_type is distinct from old.tax_document_type then
    raise exception 'Campos sensíveis do perfil só podem ser alterados por uma operação segura.'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_protect_profile_sensitive_fields on public.profiles;
create trigger trg_protect_profile_sensitive_fields
before update on public.profiles
for each row execute function public.protect_profile_sensitive_fields();

create or replace function public.protect_driver_insert()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if public.is_trusted_write_context() then
    return new;
  end if;

  if auth.uid() is null or new.user_id is distinct from auth.uid() then
    raise exception 'Motorista inválido para a sessão atual.' using errcode = '42501';
  end if;

  -- Um cadastro criado diretamente pelo app sempre inicia em análise.
  new.approval_status := 'pending';
  new.is_online := false;
  new.current_lat := null;
  new.current_lng := null;
  new.current_location := null;
  new.current_bearing := 0;
  new.current_location_source := 'unknown';
  new.last_location_at := null;
  new.rating := 0;
  new.total_trips := 0;
  new.rejection_reason := null;
  return new;
end;
$$;

drop trigger if exists trg_protect_driver_insert on public.drivers;
create trigger trg_protect_driver_insert
before insert on public.drivers
for each row execute function public.protect_driver_insert();

create or replace function public.protect_driver_sensitive_fields()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if public.is_trusted_write_context() then
    return new;
  end if;

  if new.id is distinct from old.id
     or new.user_id is distinct from old.user_id
     or new.approval_status is distinct from old.approval_status
     or new.is_online is distinct from old.is_online
     or new.current_lat is distinct from old.current_lat
     or new.current_lng is distinct from old.current_lng
     or new.current_location is distinct from old.current_location
     or new.current_bearing is distinct from old.current_bearing
     or new.current_location_source is distinct from old.current_location_source
     or new.last_location_at is distinct from old.last_location_at
     or new.rating is distinct from old.rating
     or new.total_trips is distinct from old.total_trips
     or new.rejection_reason is distinct from old.rejection_reason
     or new.created_at is distinct from old.created_at then
    raise exception 'Dados operacionais do motorista só podem ser alterados por uma RPC segura.'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_protect_driver_sensitive_fields on public.drivers;
create trigger trg_protect_driver_sensitive_fields
before update on public.drivers
for each row execute function public.protect_driver_sensitive_fields();

-- Dados de identidade alterados pelo próprio motorista continuam editáveis,
-- mas reabrem a análise e retiram o motorista de operação de forma atômica.
create or replace function public.mark_driver_identity_review_pending()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.document_number is distinct from old.document_number
     or new.birth_date is distinct from old.birth_date then
    update public.drivers
       set approval_status = 'pending',
           rejection_reason = null,
           is_online = false,
           updated_at = now()
     where id = new.id;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_driver_identity_review_pending on public.drivers;
create trigger trg_driver_identity_review_pending
after update of document_number, birth_date on public.drivers
for each row
when (
  old.document_number is distinct from new.document_number
  or old.birth_date is distinct from new.birth_date
)
execute function public.mark_driver_identity_review_pending();

create or replace function public.protect_vehicle_review_fields()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if public.is_trusted_write_context() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    new.status := 'pending';
    return new;
  end if;

  if new.id is distinct from old.id
     or new.driver_id is distinct from old.driver_id
     or new.created_at is distinct from old.created_at then
    raise exception 'O vínculo do veículo não pode ser alterado.' using errcode = '42501';
  end if;

  -- Qualquer mudança que afete a validação reabre a análise automaticamente.
  if new.brand is distinct from old.brand
     or new.model is distinct from old.model
     or new.year is distinct from old.year
     or new.color is distinct from old.color
     or new.plate is distinct from old.plate
     or new.category is distinct from old.category
     or new.vehicle_type is distinct from old.vehicle_type
     or new.photo_url is distinct from old.photo_url
     or new.registration_document_url is distinct from old.registration_document_url then
    new.status := 'pending';
  end if;

  if new.status is distinct from old.status and new.status <> 'pending' then
    raise exception 'O motorista não pode aprovar ou reprovar o próprio veículo.'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_protect_vehicle_review_fields on public.vehicles;
create trigger trg_protect_vehicle_review_fields
before insert or update on public.vehicles
for each row execute function public.protect_vehicle_review_fields();

create or replace function public.protect_document_review_fields()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if public.is_trusted_write_context() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if new.document_type = 'terms' then
      raise exception 'O aceite dos termos deve usar a RPC oficial.' using errcode = '42501';
    end if;
    new.status := 'pending';
    new.rejection_reason := null;
    return new;
  end if;

  if old.document_type = 'terms' then
    raise exception 'O aceite dos termos só pode ser alterado pela RPC oficial.' using errcode = '42501';
  end if;

  if new.id is distinct from old.id
     or new.driver_id is distinct from old.driver_id
     or new.document_type is distinct from old.document_type
     or new.created_at is distinct from old.created_at then
    raise exception 'O vínculo do documento não pode ser alterado.' using errcode = '42501';
  end if;

  if new.file_url is distinct from old.file_url then
    new.status := 'pending';
    new.rejection_reason := null;
  end if;

  if new.status is distinct from old.status and new.status <> 'pending' then
    raise exception 'O motorista não pode aprovar ou reprovar o próprio documento.'
      using errcode = '42501';
  end if;

  if new.rejection_reason is distinct from old.rejection_reason
     and not (new.status = 'pending' and new.rejection_reason is null) then
    raise exception 'O motivo da análise só pode ser alterado pela administração.'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_protect_document_review_fields on public.driver_documents;
create trigger trg_protect_document_review_fields
before insert or update on public.driver_documents
for each row execute function public.protect_document_review_fields();

-- =====================================================
-- Alteração administrativa de papel com auditoria
-- =====================================================

create or replace function public.admin_set_user_role_rpc(
  p_user_id uuid,
  p_role text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_profile public.profiles;
begin
  if not public.is_admin() then
    raise exception 'Apenas administradores.' using errcode = '42501';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'Não é permitido alterar o papel da própria conta.' using errcode = '42501';
  end if;
  if p_role not in ('client', 'driver', 'admin') then
    raise exception 'Papel de usuário inválido.' using errcode = '22023';
  end if;

  update public.profiles
     set role = p_role,
         updated_at = now()
   where id = p_user_id
   returning * into v_profile;

  if v_profile.id is null then
    raise exception 'Usuário não encontrado.' using errcode = 'P0002';
  end if;

  if p_role <> 'driver' then
    update public.drivers
       set is_online = false,
           updated_at = now()
     where user_id = p_user_id;
  end if;

  insert into public.admin_logs(admin_id, action, entity, entity_id, metadata)
  values (
    auth.uid(),
    'user_role_changed',
    'profiles',
    p_user_id,
    jsonb_build_object('role', p_role)
  );

  return to_jsonb(v_profile);
end;
$$;

revoke all on function public.admin_set_user_role_rpc(uuid, text) from public;
grant execute on function public.admin_set_user_role_rpc(uuid, text) to authenticated;

-- =====================================================
-- Revisões administrativas auditadas
-- =====================================================

create or replace function public.admin_review_vehicle_rpc(
  p_vehicle_id uuid,
  p_status text,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_vehicle public.vehicles;
begin
  if not public.is_admin() then
    raise exception 'Apenas administradores.' using errcode = '42501';
  end if;
  if p_status not in ('approved', 'rejected') then
    raise exception 'Status de veículo inválido.' using errcode = '22023';
  end if;
  if p_status = 'rejected' and coalesce(trim(p_reason), '') = '' then
    raise exception 'Informe o motivo da reprovação.' using errcode = '22023';
  end if;

  update public.vehicles
     set status = p_status,
         notes = case when p_status = 'rejected' then trim(p_reason) else null end,
         updated_at = now()
   where id = p_vehicle_id
   returning * into v_vehicle;

  if v_vehicle.id is null then
    raise exception 'Veículo não encontrado.' using errcode = 'P0002';
  end if;

  insert into public.admin_logs(admin_id, action, entity, entity_id, metadata)
  values (
    auth.uid(),
    'vehicle_review',
    'vehicles',
    p_vehicle_id,
    jsonb_build_object('status', p_status, 'reason', p_reason)
  );

  return to_jsonb(v_vehicle);
end;
$$;

revoke all on function public.admin_review_vehicle_rpc(uuid, text, text) from public;
grant execute on function public.admin_review_vehicle_rpc(uuid, text, text) to authenticated;

create or replace function public.admin_review_document_rpc(
  p_document_id uuid,
  p_status text,
  p_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_document public.driver_documents;
begin
  if not public.is_admin() then
    raise exception 'Apenas administradores.' using errcode = '42501';
  end if;
  if p_status not in ('approved', 'rejected') then
    raise exception 'Status de documento inválido.' using errcode = '22023';
  end if;
  if p_status = 'rejected' and coalesce(trim(p_reason), '') = '' then
    raise exception 'Informe o motivo da reprovação.' using errcode = '22023';
  end if;

  update public.driver_documents
     set status = p_status,
         rejection_reason = case when p_status = 'rejected' then trim(p_reason) else null end,
         updated_at = now()
   where id = p_document_id
   returning * into v_document;

  if v_document.id is null then
    raise exception 'Documento não encontrado.' using errcode = 'P0002';
  end if;

  insert into public.admin_logs(admin_id, action, entity, entity_id, metadata)
  values (
    auth.uid(),
    'driver_document_review',
    'driver_documents',
    p_document_id,
    jsonb_build_object('status', p_status, 'reason', p_reason)
  );

  return to_jsonb(v_document);
end;
$$;

revoke all on function public.admin_review_document_rpc(uuid, text, text) from public;
grant execute on function public.admin_review_document_rpc(uuid, text, text) to authenticated;

-- =====================================================
-- Modo teste protegido por configuração operacional
-- =====================================================

create or replace function public.dev_approve_current_driver_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile public.profiles;
  v_driver public.drivers;
  v_vehicle public.vehicles;
  v_allow_test_mode boolean := false;
  v_default_lat double precision := -23.561684;
  v_default_lng double precision := -46.655981;
begin
  if v_user_id is null then
    raise exception 'Usuário não autenticado.' using errcode = '42501';
  end if;

  select coalesce(allow_test_mode, false)
    into v_allow_test_mode
    from public.platform_operation_settings
   where id = 1;

  if not coalesce(v_allow_test_mode, false) then
    raise exception 'O modo de motorista teste está desativado pela operação.'
      using errcode = '42501';
  end if;

  select * into v_profile from public.profiles where id = v_user_id;

  if not found then
    insert into public.profiles (id, name, role, status)
    values (v_user_id, 'Motorista teste', 'driver', 'active')
    returning * into v_profile;
  elsif v_profile.role = 'admin' then
    raise exception 'Uma conta administrativa não pode usar o modo motorista teste.'
      using errcode = '42501';
  else
    update public.profiles
       set role = 'driver',
           status = 'active',
           updated_at = now()
     where id = v_user_id
     returning * into v_profile;
  end if;

  select * into v_driver
  from public.drivers
  where user_id = v_user_id
  limit 1;

  if not found then
    insert into public.drivers (
      id, user_id, document_number, approval_status, is_online,
      current_lat, current_lng, current_location, last_location_at,
      rating, total_trips
    ) values (
      gen_random_uuid(), v_user_id, 'TESTE', 'approved', false,
      v_default_lat, v_default_lng,
      st_setsrid(st_makepoint(v_default_lng, v_default_lat), 4326)::geography,
      now(), 5, 0
    )
    returning * into v_driver;
  else
    update public.drivers
       set approval_status = 'approved',
           rejection_reason = null,
           is_online = false,
           current_lat = coalesce(current_lat, v_default_lat),
           current_lng = coalesce(current_lng, v_default_lng),
           current_location = coalesce(
             current_location,
             st_setsrid(
               st_makepoint(coalesce(current_lng, v_default_lng), coalesce(current_lat, v_default_lat)),
               4326
             )::geography
           ),
           last_location_at = now(),
           updated_at = now()
     where id = v_driver.id
     returning * into v_driver;
  end if;

  select * into v_vehicle
  from public.vehicles
  where driver_id = v_driver.id
  order by created_at desc
  limit 1;

  if not found then
    insert into public.vehicles (
      id, driver_id, brand, model, year, color, plate, category, status
    ) values (
      gen_random_uuid(), v_driver.id, 'Honda', 'City',
      extract(year from now())::integer, 'Prata', 'TEST-1234', 'X Compact', 'approved'
    )
    returning * into v_vehicle;
  end if;

  insert into public.admin_logs(admin_id, action, entity, entity_id, metadata)
  values (
    null,
    'test_driver_self_approval',
    'drivers',
    v_driver.id,
    jsonb_build_object('user_id', v_user_id, 'allow_test_mode', true)
  );

  return jsonb_build_object(
    'profile', to_jsonb(v_profile),
    'driver', to_jsonb(v_driver),
    'vehicle', to_jsonb(v_vehicle)
  );
end;
$$;

revoke all on function public.dev_approve_current_driver_rpc() from public;
grant execute on function public.dev_approve_current_driver_rpc() to authenticated;

comment on function public.dev_approve_current_driver_rpc() is
  'Autoaprovação exclusiva para ambientes em que platform_operation_settings.allow_test_mode=true.';

notify pgrst, 'reload schema';
