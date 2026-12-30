-- Web Push subscriptions and asynchronous dispatch for in-app notifications.
-- The VAPID private key and webhook secret are intentionally NOT stored in source control.
-- Store both as Supabase Vault secrets named:
--   web_push_vapid_private_key
--   web_push_webhook_secret
-- This project already has those secrets configured.

create schema if not exists extensions;
create extension if not exists pg_net with schema extensions;

create table if not exists public.web_push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  endpoint text not null unique,
  p256dh text not null,
  auth_secret text not null,
  device_label text,
  expiration_time timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  constraint web_push_endpoint_https check (endpoint like 'https://%'),
  constraint web_push_p256dh_not_empty check (length(trim(p256dh)) > 0),
  constraint web_push_auth_not_empty check (length(trim(auth_secret)) > 0)
);

create index if not exists web_push_subscriptions_user_id_idx
  on public.web_push_subscriptions(user_id);

alter table public.web_push_subscriptions enable row level security;
grant select, insert, update, delete on public.web_push_subscriptions to authenticated;

drop policy if exists web_push_subscriptions_read_own on public.web_push_subscriptions;
create policy web_push_subscriptions_read_own on public.web_push_subscriptions
  for select to authenticated using ((select auth.uid()) = user_id);
drop policy if exists web_push_subscriptions_insert_own on public.web_push_subscriptions;
create policy web_push_subscriptions_insert_own on public.web_push_subscriptions
  for insert to authenticated with check ((select auth.uid()) = user_id);
drop policy if exists web_push_subscriptions_update_own on public.web_push_subscriptions;
create policy web_push_subscriptions_update_own on public.web_push_subscriptions
  for update to authenticated using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
drop policy if exists web_push_subscriptions_delete_own on public.web_push_subscriptions;
create policy web_push_subscriptions_delete_own on public.web_push_subscriptions
  for delete to authenticated using ((select auth.uid()) = user_id);

create or replace function public.get_web_push_runtime_secrets()
returns jsonb
language sql
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'vapid_private_key',
      (select decrypted_secret from vault.decrypted_secrets where name = 'web_push_vapid_private_key'),
    'webhook_secret',
      (select decrypted_secret from vault.decrypted_secrets where name = 'web_push_webhook_secret')
  );
$$;
revoke all on function public.get_web_push_runtime_secrets() from public, anon, authenticated;
grant execute on function public.get_web_push_runtime_secrets() to service_role;

create or replace function public.dispatch_web_push_notification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  hook_secret text;
begin
  select decrypted_secret into hook_secret
  from vault.decrypted_secrets
  where name = 'web_push_webhook_secret';

  if hook_secret is not null then
    perform net.http_post(
      url := 'https://sqjqjlejcdonbgthvtkm.supabase.co/functions/v1/send-web-push',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-webhook-secret', hook_secret
      ),
      body := jsonb_build_object(
        'type', 'INSERT',
        'schema', 'public',
        'table', 'notifications',
        'record', jsonb_build_object(
          'id', new.id,
          'recipient_user_id', new.recipient_user_id
        ),
        'old_record', null
      ),
      timeout_milliseconds := 5000
    );
  end if;
  return new;
end;
$$;
revoke all on function public.dispatch_web_push_notification() from public, anon, authenticated;

drop trigger if exists trg_dispatch_web_push_notification on public.notifications;
create trigger trg_dispatch_web_push_notification
after insert on public.notifications
for each row execute function public.dispatch_web_push_notification();
