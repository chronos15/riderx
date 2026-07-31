-- Etapa 6.11 - App motorista funcional: veículos, documentos, Storage e online seguro.

alter table public.vehicles
  add column if not exists vehicle_type text not null default 'car',
  add column if not exists photo_url text,
  add column if not exists is_primary boolean not null default false,
  add column if not exists registration_document_url text,
  add column if not exists notes text;

alter table public.vehicles drop constraint if exists vehicles_vehicle_type_check;
alter table public.vehicles
  add constraint vehicles_vehicle_type_check
  check (vehicle_type in ('car', 'moto'));

create unique index if not exists ux_vehicles_primary_per_driver
  on public.vehicles(driver_id)
  where is_primary = true;

with ranked_documents as (
  select id,
         row_number() over (
           partition by driver_id, document_type
           order by updated_at desc nulls last, created_at desc, id desc
         ) as rn
  from public.driver_documents
)
delete from public.driver_documents dd
using ranked_documents r
where dd.id = r.id and r.rn > 1;

create unique index if not exists ux_driver_documents_type
  on public.driver_documents(driver_id, document_type);

create index if not exists idx_driver_documents_status
  on public.driver_documents(driver_id, status);

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'driver-documents',
  'driver-documents',
  false,
  10485760,
  array['image/jpeg','image/png','image/webp','application/pdf']
)
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'driver-vehicles',
  'driver-vehicles',
  false,
  8388608,
  array['image/jpeg','image/png','image/webp']
)
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;


-- Permite remover um veículo próprio pelo aplicativo.
drop policy if exists "vehicles_delete_own_or_admin" on public.vehicles;
create policy "vehicles_delete_own_or_admin"
on public.vehicles for delete
to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.drivers d
    where d.id = vehicles.driver_id and d.user_id = auth.uid()
  )
);

-- Cada motorista grava somente dentro de uma pasta cujo primeiro segmento é seu auth.uid().
drop policy if exists "driver_storage_select_own_or_admin" on storage.objects;
create policy "driver_storage_select_own_or_admin"
on storage.objects for select
to authenticated
using (
  bucket_id in ('driver-documents', 'driver-vehicles')
  and (
    (storage.foldername(name))[1] = auth.uid()::text
    or public.is_admin()
  )
);

drop policy if exists "driver_storage_insert_own" on storage.objects;
create policy "driver_storage_insert_own"
on storage.objects for insert
to authenticated
with check (
  bucket_id in ('driver-documents', 'driver-vehicles')
  and (storage.foldername(name))[1] = auth.uid()::text
);

drop policy if exists "driver_storage_update_own_or_admin" on storage.objects;
create policy "driver_storage_update_own_or_admin"
on storage.objects for update
to authenticated
using (
  bucket_id in ('driver-documents', 'driver-vehicles')
  and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin())
)
with check (
  bucket_id in ('driver-documents', 'driver-vehicles')
  and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin())
);

drop policy if exists "driver_storage_delete_own_or_admin" on storage.objects;
create policy "driver_storage_delete_own_or_admin"
on storage.objects for delete
to authenticated
using (
  bucket_id in ('driver-documents', 'driver-vehicles')
  and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin())
);


create or replace function public.mark_driver_review_pending()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status = 'pending' then
    update public.drivers
       set approval_status = 'pending',
           is_online = false,
           updated_at = now()
     where id = new.driver_id;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_vehicle_review_pending on public.vehicles;
create trigger trg_vehicle_review_pending
after insert or update of brand, model, year, color, plate, category, vehicle_type, photo_url, status
on public.vehicles
for each row
when (new.status = 'pending')
execute function public.mark_driver_review_pending();

drop trigger if exists trg_document_review_pending on public.driver_documents;
create trigger trg_document_review_pending
after insert or update of file_url, status
on public.driver_documents
for each row
when (new.status = 'pending')
execute function public.mark_driver_review_pending();


create or replace function public.mark_driver_review_pending_after_delete()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.drivers
     set approval_status = 'pending',
         is_online = false,
         updated_at = now()
   where id = old.driver_id;
  return old;
end;
$$;

drop trigger if exists trg_vehicle_review_pending_delete on public.vehicles;
create trigger trg_vehicle_review_pending_delete
after delete on public.vehicles
for each row execute function public.mark_driver_review_pending_after_delete();

drop trigger if exists trg_document_review_pending_delete on public.driver_documents;
create trigger trg_document_review_pending_delete
after delete on public.driver_documents
for each row execute function public.mark_driver_review_pending_after_delete();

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
    raise exception 'Usuário não autenticado.';
  end if;

  insert into public.profiles (id, name, phone, role, status)
  values (
    v_user.id,
    coalesce(v_user.raw_user_meta_data ->> 'name', split_part(coalesce(v_user.email, ''), '@', 1)),
    coalesce(v_user.raw_user_meta_data ->> 'phone', ''),
    'driver',
    'active'
  )
  on conflict (id) do update
    set role = 'driver', updated_at = now()
  returning * into v_profile;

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

grant execute on function public.ensure_driver_profile_rpc() to authenticated;

create or replace function public.accept_driver_terms_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_document public.driver_documents;
begin
  select * into v_driver from public.drivers where user_id = auth.uid();
  if v_driver.id is null then
    raise exception 'Cadastro de motorista não encontrado.';
  end if;

  insert into public.driver_documents (
    driver_id, document_type, file_url, status, rejection_reason, created_at, updated_at
  ) values (
    v_driver.id, 'terms', null, 'approved', null, now(), now()
  )
  on conflict (driver_id, document_type)
  do update set status = 'approved', rejection_reason = null, updated_at = now()
  returning * into v_document;

  return jsonb_build_object('document', to_jsonb(v_document));
end;
$$;

grant execute on function public.accept_driver_terms_rpc() to authenticated;

create or replace function public.submit_driver_for_review_rpc()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_missing text[] := array[]::text[];
  v_required text[] := array['cnh_front','cnh_back','profile_photo','vehicle_document','terms'];
  v_type text;
begin
  select * into v_driver from public.drivers where user_id = auth.uid();
  if v_driver.id is null then
    raise exception 'Cadastro de motorista não encontrado.';
  end if;

  if not exists (
    select 1 from public.vehicles v
    where v.driver_id = v_driver.id and coalesce(v.status, 'pending') <> 'rejected'
  ) then
    v_missing := array_append(v_missing, 'vehicle');
  end if;

  foreach v_type in array v_required loop
    if not exists (
      select 1 from public.driver_documents dd
      where dd.driver_id = v_driver.id
        and dd.document_type = v_type
        and dd.status in ('pending','approved')
    ) then
      v_missing := array_append(v_missing, v_type);
    end if;
  end loop;

  if cardinality(v_missing) > 0 then
    return jsonb_build_object(
      'ok', false,
      'missing', to_jsonb(v_missing),
      'message', 'Existem requisitos pendentes para enviar o cadastro.'
    );
  end if;

  update public.drivers
     set approval_status = 'pending', is_online = false, updated_at = now()
   where id = v_driver.id
   returning * into v_driver;

  return jsonb_build_object(
    'ok', true,
    'driver', to_jsonb(v_driver),
    'message', 'Cadastro enviado para análise.'
  );
end;
$$;

grant execute on function public.submit_driver_for_review_rpc() to authenticated;

create or replace function public.set_driver_online_v2(p_status boolean)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_driver public.drivers;
  v_vehicle public.vehicles;
begin
  select * into v_driver from public.drivers where user_id = auth.uid();
  if v_driver.id is null then
    raise exception 'Cadastro de motorista não encontrado.';
  end if;

  if p_status then
    if v_driver.approval_status <> 'approved' then
      raise exception 'Seu cadastro ainda não foi aprovado.';
    end if;

    select * into v_vehicle
      from public.vehicles
     where driver_id = v_driver.id
       and coalesce(status, 'pending') <> 'rejected'
     order by is_primary desc, created_at asc
     limit 1;

    if v_vehicle.id is null then
      raise exception 'Cadastre ao menos um veículo antes de ficar online.';
    end if;
  end if;

  update public.drivers
     set is_online = p_status,
         last_location_at = case when p_status then now() else last_location_at end,
         updated_at = now()
   where id = v_driver.id
   returning * into v_driver;

  return jsonb_build_object(
    'ok', true,
    'driver', to_jsonb(v_driver),
    'vehicle', case when v_vehicle.id is null then null else to_jsonb(v_vehicle) end
  );
end;
$$;

grant execute on function public.set_driver_online_v2(boolean) to authenticated;

notify pgrst, 'reload schema';
