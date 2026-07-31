-- Etapa 9 - Firebase Cloud Messaging, dispositivos e preferencias.
-- Nenhuma credencial do Firebase e armazenada no banco.

create table if not exists public.notification_preferences (
  user_id uuid not null references public.profiles(id) on delete cascade,
  app_type text not null check (app_type in ('client','driver','admin')),
  notifications_enabled boolean not null default true,
  ride_updates_enabled boolean not null default true,
  ride_offers_enabled boolean not null default true,
  account_enabled boolean not null default true,
  sound_enabled boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, app_type)
);

create table if not exists public.push_device_tokens (
  token text primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  app_type text not null check (app_type in ('client','driver','admin')),
  platform text not null check (platform in ('android','ios','web','macos','windows','linux','unknown')),
  active boolean not null default true,
  last_seen_at timestamptz not null default now(),
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_push_device_tokens_user_active
  on public.push_device_tokens(user_id, app_type, active);

create table if not exists public.push_notification_logs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  app_type text not null check (app_type in ('client','driver','admin')),
  event_type text not null,
  title text not null,
  body text not null,
  data jsonb not null default '{}'::jsonb,
  idempotency_key text not null unique,
  status text not null default 'queued' check (status in ('queued','sent','failed','skipped')),
  provider_message_id text,
  error_message text,
  sent_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_push_notification_logs_user_created
  on public.push_notification_logs(user_id, created_at desc);

alter table public.notification_preferences enable row level security;
alter table public.push_device_tokens enable row level security;
alter table public.push_notification_logs enable row level security;

drop policy if exists notification_preferences_own_select on public.notification_preferences;
create policy notification_preferences_own_select on public.notification_preferences
  for select to authenticated using (user_id = auth.uid() or public.is_admin());

drop policy if exists notification_preferences_own_insert on public.notification_preferences;
create policy notification_preferences_own_insert on public.notification_preferences
  for insert to authenticated with check (user_id = auth.uid());

drop policy if exists notification_preferences_own_update on public.notification_preferences;
create policy notification_preferences_own_update on public.notification_preferences
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists push_device_tokens_own_select on public.push_device_tokens;
create policy push_device_tokens_own_select on public.push_device_tokens
  for select to authenticated using (user_id = auth.uid() or public.is_admin());

drop policy if exists push_device_tokens_own_delete on public.push_device_tokens;
create policy push_device_tokens_own_delete on public.push_device_tokens
  for delete to authenticated using (user_id = auth.uid());

drop policy if exists push_notification_logs_own_select on public.push_notification_logs;
create policy push_notification_logs_own_select on public.push_notification_logs
  for select to authenticated using (user_id = auth.uid() or public.is_admin());

revoke all on public.push_device_tokens from anon, authenticated;
revoke all on public.notification_preferences from anon;
revoke all on public.push_notification_logs from anon, authenticated;
grant select, delete on public.push_device_tokens to authenticated;
grant select, insert, update on public.notification_preferences to authenticated;
grant select on public.push_notification_logs to authenticated;

create or replace function public.get_notification_preferences_rpc(p_app_type text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_preferences public.notification_preferences;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  if p_app_type not in ('client','driver','admin') then raise exception 'Aplicativo invalido.'; end if;

  insert into public.notification_preferences(user_id, app_type)
  values(v_user, p_app_type)
  on conflict (user_id, app_type) do nothing;

  select * into v_preferences
  from public.notification_preferences
  where user_id = v_user and app_type = p_app_type;

  return to_jsonb(v_preferences);
end;
$$;

create or replace function public.save_notification_preferences_rpc(
  p_app_type text,
  p_notifications_enabled boolean,
  p_ride_updates_enabled boolean default true,
  p_ride_offers_enabled boolean default true,
  p_account_enabled boolean default true,
  p_sound_enabled boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_preferences public.notification_preferences;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  if p_app_type not in ('client','driver','admin') then raise exception 'Aplicativo invalido.'; end if;

  insert into public.notification_preferences(
    user_id, app_type, notifications_enabled, ride_updates_enabled,
    ride_offers_enabled, account_enabled, sound_enabled, updated_at
  ) values (
    v_user, p_app_type, coalesce(p_notifications_enabled,true),
    coalesce(p_ride_updates_enabled,true), coalesce(p_ride_offers_enabled,true),
    coalesce(p_account_enabled,true), coalesce(p_sound_enabled,true), now()
  )
  on conflict (user_id, app_type) do update set
    notifications_enabled = excluded.notifications_enabled,
    ride_updates_enabled = excluded.ride_updates_enabled,
    ride_offers_enabled = excluded.ride_offers_enabled,
    account_enabled = excluded.account_enabled,
    sound_enabled = excluded.sound_enabled,
    updated_at = now()
  returning * into v_preferences;

  return to_jsonb(v_preferences);
end;
$$;

create or replace function public.register_push_token_rpc(
  p_token text,
  p_app_type text,
  p_platform text default 'unknown'
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_token public.push_device_tokens;
begin
  if v_user is null then raise exception 'Usuario nao autenticado.'; end if;
  if length(trim(coalesce(p_token,''))) < 20 then raise exception 'Token push invalido.'; end if;
  if p_app_type not in ('client','driver','admin') then raise exception 'Aplicativo invalido.'; end if;
  if p_platform not in ('android','ios','web','macos','windows','linux','unknown') then p_platform := 'unknown'; end if;

  insert into public.push_device_tokens(token,user_id,app_type,platform,active,last_seen_at,last_error,updated_at)
  values(trim(p_token),v_user,p_app_type,p_platform,true,now(),null,now())
  on conflict (token) do update set
    user_id = excluded.user_id,
    app_type = excluded.app_type,
    platform = excluded.platform,
    active = true,
    last_seen_at = now(),
    last_error = null,
    updated_at = now()
  returning * into v_token;

  insert into public.notification_preferences(user_id,app_type)
  values(v_user,p_app_type) on conflict (user_id,app_type) do nothing;

  return jsonb_build_object('registered',true,'app_type',v_token.app_type,'platform',v_token.platform,'last_seen_at',v_token.last_seen_at);
end;
$$;

create or replace function public.unregister_push_token_rpc(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare v_count integer;
begin
  if auth.uid() is null then raise exception 'Usuario nao autenticado.'; end if;
  delete from public.push_device_tokens where token=trim(p_token) and user_id=auth.uid();
  get diagnostics v_count = row_count;
  return jsonb_build_object('removed',v_count>0);
end;
$$;

grant execute on function public.get_notification_preferences_rpc(text) to authenticated;
grant execute on function public.save_notification_preferences_rpc(text,boolean,boolean,boolean,boolean,boolean) to authenticated;
grant execute on function public.register_push_token_rpc(text,text,text) to authenticated;
grant execute on function public.unregister_push_token_rpc(text) to authenticated;

do $$
begin
  if not exists(select 1 from pg_publication where pubname='supabase_realtime') then
    create publication supabase_realtime;
  end if;
  begin alter publication supabase_realtime add table public.push_notification_logs;
  exception when duplicate_object then null; end;
end $$;
