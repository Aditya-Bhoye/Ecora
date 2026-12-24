-- Personalization round 2: smart reminders, delivered in an in-app inbox and by email.
--   * price drop     : a wishlisted product gets cheaper
--   * back in stock  : a wishlisted product that was sold out can be bought again
--   * restock        : something that runs out (soap, toothbrush, soapnut…) was bought long enough ago
-- Buyers can turn the emails off; the in-app inbox always works.

-- ---------- in-app notifications ----------
create table if not exists public.notifications (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  kind       text not null check (kind in ('price_drop', 'back_in_stock', 'restock')),
  title      text not null,
  body       text not null default '',
  product_id uuid references public.products (id) on delete cascade,
  created_at timestamptz not null default now(),
  read_at    timestamptz
);
alter table public.notifications enable row level security;
create index if not exists notifications_user_idx on public.notifications (user_id, created_at desc);

-- Email opt-out lives with the other personal preferences
alter table public.user_preferences add column if not exists email_reminders boolean not null default true;

-- How often a product typically needs buying again (null = it lasts; no restock reminders)
alter table public.products add column if not exists restock_days int check (restock_days is null or restock_days between 7 and 365);

-- Typical replacement cycles for the consumables in the catalogue
update public.products set restock_days = case
  when title ilike '%toothbrush%' then 90
  when title ilike '%datun%' then 30
  when title ilike '%cotton buds%' then 60
  when title ilike '%floss%' then 60
  when title ilike '%soapnut%' then 60
  when title ilike '%dish soap%' or title ilike '%laundry soap%' then 45
  when title ilike '%soap%' and title not ilike '%dish%' and title not ilike '%soap dish%' then 45
  when title ilike '%shampoo bar%' or title ilike '%conditioner bar%' then 60
  when title ilike '%face wash%' then 45
  when title ilike '%deodorant%' then 60
  when title ilike '%lip balm%' then 60
  when title ilike '%baking soda%' then 60
  when title ilike '%vinegar%' then 45
  when title ilike '%bin liner%' then 30
  when title ilike '%dishcloth%' or title ilike '%scrubber%' or title ilike '%loofah%' or title ilike '%sponge%' then 60
  when title ilike '%aloe vera gel%' then 60
  when title ilike '%face mask%' or title ilike '%multani%' then 60
  when title ilike '%makeup remover pads%' then 180
  else restock_days end
where restock_days is null;

/** Adds an inbox entry and, unless the buyer opted out, queues the matching email. */
create or replace function public._notify(p_user uuid, p_kind text, p_title text, p_body text, p_product uuid, p_email jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  u profiles;
begin
  select * into u from profiles where id = p_user and is_active;
  if u.id is null then return; end if;
  insert into notifications (user_id, kind, title, body, product_id) values (p_user, p_kind, p_title, p_body, p_product);
  if coalesce((select email_reminders from user_preferences where user_id = p_user), true) then
    perform public._queue_email(u.email, p_kind, jsonb_build_object('name', u.name) || p_email);
  end if;
end $$;

-- ---------- price drop / back in stock (wishlist) ----------
create or replace function public._wishlist_watch_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  w record;
  back boolean := old.stock = 0 and new.stock > 0;
  cheaper boolean := new.price < old.price;
  v_kind text;
begin
  if new.status <> 'approved' or not (back or cheaper) then return new; end if;
  v_kind := case when back then 'back_in_stock' else 'price_drop' end;
  for w in select user_id from wishlist_items where product_id = new.id loop
    -- One alert per product and kind per buyer per day, so repeated edits do not spam
    continue when exists (select 1 from notifications n where n.user_id = w.user_id and n.product_id = new.id
                          and n.kind = v_kind and n.created_at > now() - interval '24 hours');
    perform public._notify(
      w.user_id, v_kind,
      case when back then 'Back in stock: ' || new.title else 'Price drop: ' || new.title end,
      case when back then 'Something on your wishlist is available again.'
           else 'Now ₹' || trim(to_char(new.price, 'FM999999990.##')) || ', was ₹' || trim(to_char(old.price, 'FM999999990.##')) || '.' end,
      new.id,
      jsonb_build_object('product', public._product_json(new), 'oldPrice', old.price));
  end loop;
  return new;
end $$;

drop trigger if exists products_wishlist_watch on public.products;
create trigger products_wishlist_watch after update of price, stock on public.products
  for each row when (new.price < old.price or (old.stock = 0 and new.stock > 0))
  execute function public._wishlist_watch_trigger();

-- ---------- restock ----------
create table if not exists public.restock_reminders (
  user_id    uuid not null references public.profiles (id) on delete cascade,
  product_id uuid not null references public.products (id) on delete cascade,
  order_id   uuid not null references public.orders (id) on delete cascade,
  sent_at    timestamptz not null default now(),
  primary key (user_id, product_id, order_id)
);
alter table public.restock_reminders enable row level security;

/** Latest real purchase of each restockable product per buyer, with when it is due again. */
create or replace function public._restock_due(p_user uuid default null) returns table (user_id uuid, product_id uuid, order_id uuid, due_at timestamptz)
language sql stable security definer set search_path = public as $$
  select distinct on (o.buyer_id, oi.product_id) o.buyer_id, oi.product_id, o.id, o.created_at + make_interval(days => p.restock_days)
  from orders o
  join order_items oi on oi.order_id = o.id
  join products p on p.id = oi.product_id
  where p.restock_days is not null
    and o.order_status <> 'cancelled' and (o.payment_method = 'cod' or o.payment_status = 'paid')
    and (p_user is null or o.buyer_id = p_user)
  order by o.buyer_id, oi.product_id, o.created_at desc
$$;

/** Daily job: remind buyers whose consumables are due, once per purchase, unless it is already in their bag. */
create or replace function public.queue_restock_reminders() returns int
language plpgsql security definer set search_path = public as $$
declare
  r record;
  p products;
  n int := 0;
begin
  for r in select * from public._restock_due() d where d.due_at <= now() loop
    continue when exists (select 1 from restock_reminders x where x.user_id = r.user_id and x.product_id = r.product_id and x.order_id = r.order_id);
    continue when exists (select 1 from cart_items c where c.user_id = r.user_id and c.product_id = r.product_id);
    select * into p from products where id = r.product_id and status = 'approved' and stock > 0;
    continue when p.id is null;
    perform public._notify(r.user_id, 'restock', 'Time to restock: ' || p.title,
      'You bought this a while ago. Running low? Reorder in a tap.', p.id,
      jsonb_build_object('product', public._product_json(p)));
    insert into restock_reminders (user_id, product_id, order_id) values (r.user_id, r.product_id, r.order_id);
    n := n + 1;
  end loop;
  return n;
end $$;

/** Products the caller is due (or nearly due, within a week) to buy again, for the Home "Time to restock" row. */
create or replace function public.my_restock() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare me profiles := public._me();
begin
  return jsonb_build_object('products', coalesce((
    select jsonb_agg(public._product_json(p) order by d.due_at)
    from public._restock_due(me.id) d join products p on p.id = d.product_id
    where d.due_at <= now() + interval '7 days' and p.status = 'approved' and p.stock > 0
      and not exists (select 1 from cart_items c where c.user_id = me.id and c.product_id = p.id)), '[]'::jsonb));
end $$;

-- ---------- inbox API ----------
create or replace function public.my_notifications(p_limit int default 50) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare me profiles := public._me();
begin
  return jsonb_build_object(
    'unread', (select count(*) from notifications where user_id = me.id and read_at is null),
    'emailReminders', coalesce((select email_reminders from user_preferences where user_id = me.id), true),
    'notifications', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', n.id, 'kind', n.kind, 'title', n.title, 'body', n.body, 'createdAt', n.created_at, 'read', n.read_at is not null,
        'product', (select public._product_json(p) from products p where p.id = n.product_id)) order by n.created_at desc)
      from (select * from notifications where user_id = me.id order by created_at desc limit least(greatest(coalesce(p_limit, 50), 1), 100)) n
    ), '[]'::jsonb));
end $$;

/** Marks the given notifications (or all, when p_ids is null) as read. */
create or replace function public.read_notifications(p_ids bigint[] default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me profiles := public._me();
begin
  update notifications set read_at = now() where user_id = me.id and read_at is null and (p_ids is null or id = any(p_ids));
  return jsonb_build_object('unread', (select count(*) from notifications where user_id = me.id and read_at is null));
end $$;

create or replace function public.set_email_reminders(p_on boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me profiles := public._me();
begin
  insert into user_preferences (user_id, email_reminders) values (me.id, p_on)
  on conflict (user_id) do update set email_reminders = excluded.email_reminders, updated_at = now();
  return jsonb_build_object('emailReminders', p_on);
end $$;

revoke execute on function public._notify(uuid, text, text, text, uuid, jsonb), public._wishlist_watch_trigger(),
  public._restock_due(uuid), public.queue_restock_reminders() from public, anon, authenticated;
revoke execute on function public.my_restock(), public.my_notifications(int), public.read_notifications(bigint[]),
  public.set_email_reminders(boolean) from public, anon;
grant execute on function public.my_restock(), public.my_notifications(int), public.read_notifications(bigint[]),
  public.set_email_reminders(boolean) to authenticated;

-- Daily restock run at 10:00 IST (04:30 UTC), only where pg_cron exists (i.e. on Supabase)
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'ecora-restock-reminders';
    perform cron.schedule('ecora-restock-reminders', '30 4 * * *', 'select public.queue_restock_reminders()');
  end if;
end $$;
