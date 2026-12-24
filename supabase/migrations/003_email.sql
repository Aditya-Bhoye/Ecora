-- Transactional emails via an outbox: triggers queue messages, the send-emails Edge Function delivers them.
-- Kinds: order_confirmed, order_shipped, order_delivered, order_cancelled, cart_reminder.

create table if not exists public.email_outbox (
  id         bigint generated always as identity primary key,
  to_email   text not null,
  kind       text not null,
  payload    jsonb not null,
  status     text not null default 'pending' check (status in ('pending', 'sending', 'sent', 'failed')),
  attempts   int not null default 0,
  last_error text,
  created_at timestamptz not null default now(),
  sent_at    timestamptz,
  claimed_at timestamptz
);
create index if not exists email_outbox_pending_idx on public.email_outbox (status, created_at);
alter table public.email_outbox enable row level security;

-- One reminder per cart state: a reminder is sent again only after the cart changes
create table if not exists public.cart_reminders (
  user_id         uuid primary key references public.profiles (id) on delete cascade,
  cart_updated_at timestamptz not null,
  sent_at         timestamptz not null default now()
);
alter table public.cart_reminders enable row level security;

-- Server-side settings (edge function URL, cron secret, reminder delay). Never exposed to the app.
create table if not exists public.app_settings (key text primary key, value text not null);
alter table public.app_settings enable row level security;
insert into public.app_settings (key, value) values ('cart_reminder_after', '6 hours') on conflict do nothing;

create or replace function public._queue_email(p_to text, p_kind text, p_payload jsonb) returns void
language sql security definer set search_path = public as $$
  insert into email_outbox (to_email, kind, payload) select p_to, p_kind, p_payload where coalesce(p_to, '') <> ''
$$;

-- Order emails: confirmation when a COD order is placed or an online order is paid, then status updates
create or replace function public._order_email_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  buyer profiles;
  kind text;
begin
  select * into buyer from profiles where id = new.buyer_id;
  if tg_op = 'INSERT' then
    if new.payment_method = 'cod' then kind := 'order_confirmed'; end if;
  else
    if new.payment_method = 'online' and new.payment_status = 'paid' and old.payment_status <> 'paid' then
      kind := 'order_confirmed';
    elsif new.order_status <> old.order_status and new.order_status in ('shipped', 'delivered', 'cancelled') then
      kind := 'order_' || new.order_status;
    end if;
  end if;
  if kind is not null then
    -- Only the order id is stored; claim_emails() attaches the full order (items, totals) at send time
    perform public._queue_email(buyer.email, kind, jsonb_build_object('orderId', new.id, 'name', buyer.name));
  end if;
  return new;
end $$;
drop trigger if exists orders_email on public.orders;
create trigger orders_email after insert or update on public.orders for each row execute function public._order_email_trigger();

-- Called by the sender: atomically takes a batch of due emails (stale "sending" rows are retried)
create or replace function public.claim_emails(p_limit int default 20) returns jsonb
language plpgsql security definer set search_path = public as $$
declare claimed jsonb;
begin
  update email_outbox set status = 'pending' where status = 'sending' and claimed_at < now() - interval '10 minutes';
  with batch as (
    select id from email_outbox where status = 'pending' and attempts < 5 order by created_at limit p_limit for update skip locked
  ), upd as (
    update email_outbox e set status = 'sending', attempts = e.attempts + 1, claimed_at = now()
    from batch where e.id = batch.id returning e.*
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', u.id, 'to', u.to_email, 'kind', u.kind,
    -- Order emails get the full, current order (items, totals, address) at send time
    'payload', case when u.payload ? 'orderId'
                    then u.payload || jsonb_build_object('order', (select public._order_json(o) from orders o where o.id = (u.payload ->> 'orderId')::uuid))
                    else u.payload end)), '[]'::jsonb)
  into claimed from upd u;
  return claimed;
end $$;

create or replace function public.finish_email(p_id bigint, p_ok boolean, p_error text default null) returns void
language sql security definer set search_path = public as $$
  update email_outbox set
    status = case when p_ok then 'sent' when attempts >= 5 then 'failed' else 'pending' end,
    sent_at = case when p_ok then now() end,
    last_error = case when p_ok then null else left(p_error, 500) end
  where id = p_id
$$;

-- Queues "you left items in your cart" for carts untouched for the configured delay (default 6 hours)
create or replace function public.queue_cart_reminders() returns int
language plpgsql security definer set search_path = public as $$
declare
  delay interval := coalesce((select value from app_settings where key = 'cart_reminder_after'), '6 hours')::interval;
  n int := 0;
  c record;
begin
  for c in
    select ci.user_id, max(ci.updated_at) as last_change
    from cart_items ci join products p on p.id = ci.product_id and p.status = 'approved' and p.stock > 0
    group by ci.user_id
    having max(ci.updated_at) < now() - delay
  loop
    -- Skip if we already reminded about this exact cart state
    continue when exists (select 1 from cart_reminders r where r.user_id = c.user_id and r.cart_updated_at >= c.last_change);
    perform public._queue_email(
      (select email from profiles where id = c.user_id and is_active),
      'cart_reminder',
      jsonb_build_object('name', (select name from profiles where id = c.user_id), 'cart', public._cart_json(c.user_id)));
    insert into cart_reminders (user_id, cart_updated_at, sent_at) values (c.user_id, c.last_change, now())
    on conflict (user_id) do update set cart_updated_at = excluded.cart_updated_at, sent_at = now();
    n := n + 1;
  end loop;
  return n;
end $$;

-- Cart activity counts as a change: new rows already get created_at = updated_at = now()
create or replace function public._cart_insert_touch() returns trigger language plpgsql as $$
begin new.updated_at := now(); return new; end $$;
drop trigger if exists cart_items_insert_touch on public.cart_items;
create trigger cart_items_insert_touch before insert on public.cart_items for each row execute function public._cart_insert_touch();

-- Pokes the send-emails Edge Function (URL and secret live in app_settings, set by tools/deploy.js)
create or replace function public._kick_email_sender() returns void
language plpgsql security definer set search_path = public as $$
declare
  url text := (select value from app_settings where key = 'send_emails_url');
  secret text := (select value from app_settings where key = 'cron_secret');
begin
  if url is null or secret is null then return; end if;
  if not exists (select 1 from email_outbox where status = 'pending' and attempts < 5) then return; end if;
  perform net.http_post(url := url, headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-secret', secret),
                        body := '{}'::jsonb, timeout_milliseconds := 30000);
end $$;

-- Scheduled jobs (only where pg_cron and pg_net exist, i.e. on Supabase)
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron')
     and exists (select 1 from pg_available_extensions where name = 'pg_net') then
    create extension if not exists pg_net;
    create extension if not exists pg_cron;
    perform cron.unschedule(jobid) from cron.job where jobname in ('ecora-send-emails', 'ecora-cart-reminders');
    perform cron.schedule('ecora-send-emails', '* * * * *', 'select public._kick_email_sender()');
    perform cron.schedule('ecora-cart-reminders', '*/15 * * * *', 'select public.queue_cart_reminders()');
  end if;
end $$;

-- Only the service role (Edge Functions) may drive the outbox
revoke execute on function public.claim_emails(int), public.finish_email(bigint, boolean, text), public.queue_cart_reminders(),
  public._queue_email(text, text, jsonb), public._kick_email_sender(), public._order_email_trigger(), public._cart_insert_touch()
  from public, anon, authenticated;
grant execute on function public.claim_emails(int), public.finish_email(bigint, boolean, text), public.queue_cart_reminders() to service_role;
