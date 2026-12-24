-- Offer emails, with consent:
--   * welcome_offer  : a week after sign-up with no order yet, WELCOME10 (if it still applies) + taste picks
--   * wishlist_nudge : saved items still waiting after 3 days, with the best coupon for them (at most every 14 days)
--   * offer_campaign : an admin sends a message (+ optional coupon) to every opted-in buyer, each with their own picks
-- Buyers switch offer emails off in the app or with the one-click unsubscribe link in every offer email.

alter table public.user_preferences add column if not exists offer_emails boolean not null default true;

-- What offers each buyer was sent, so nothing repeats
create table if not exists public.offer_log (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references public.profiles (id) on delete cascade,
  kind        text not null check (kind in ('welcome_offer', 'wishlist_nudge', 'offer_campaign')),
  campaign_id uuid,
  created_at  timestamptz not null default now()
);
create index if not exists offer_log_user_idx on public.offer_log (user_id, kind, created_at desc);
alter table public.offer_log enable row level security;

create table if not exists public.offer_campaigns (
  id          uuid primary key default gen_random_uuid(),
  subject     text not null check (length(trim(subject)) between 3 and 120),
  message     text not null check (length(trim(message)) between 3 and 600),
  coupon_code text references public.coupons (code) on delete set null,
  created_by  uuid references public.profiles (id) on delete set null,
  recipients  int not null default 0,
  created_at  timestamptz not null default now()
);
alter table public.offer_campaigns enable row level security;

-- ---------- taste picks for any buyer (my_picks now wraps this) ----------
create or replace function public._picks_for(p_user uuid, p_limit int default 12) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  stop text[] := array['and', 'with', 'the', 'for', 'from', 'natural', 'organic', 'pure', 'made', 'food', 'grade', 'free', 'based'];
  pref user_preferences;
  result jsonb;
begin
  select * into pref from user_preferences where user_id = p_user;
  with seeds as (
    select product_id, max(w) as w, max(added) as added from (
      select product_id, 3 as w, created_at as added from cart_items where user_id = p_user
      union all
      select product_id, 2, created_at from wishlist_items where user_id = p_user
    ) s group by product_id
  ),
  sp as (select p.id, p.category_id, p.materials, p.price, s.w from seeds s join products p on p.id = s.product_id),
  cats as (
    select category_id, sum(w)::numeric as weight from (
      select category_id, w from sp
      union all
      select unnest(coalesce(pref.categories, '{}')), 2
    ) c group by category_id
  ),
  words as (
    select distinct t as word from (
      select regexp_split_to_table(lower(sp.materials), '[^a-z]+') as t from sp
      union all
      select unnest(coalesce(pref.materials, '{}'))
    ) w
    where length(t) >= 3 and t <> all(stop)
  ),
  band as (
    select case when count(*) > 0 then percentile_cont(0.5) within group (order by price) * 0.6 else (case when pref.budget is null then null else 0 end) end as lo,
           case when count(*) > 0 then percentile_cont(0.5) within group (order by price) * 1.6 else pref.budget end as hi
    from sp
  ),
  together as (
    select b.product_id, count(*) as n
    from order_items a join order_items b on b.order_id = a.order_id and b.product_id <> a.product_id
    where a.product_id in (select product_id from seeds) and b.product_id is not null
    group by b.product_id
  ),
  cand as (
    select p,
      coalesce(c.weight, 0)
      + 2 * (select count(*) from words w where w.word = any(regexp_split_to_array(lower(p.materials), '[^a-z]+')))
      + 3 * coalesce(t.n, 0)
      + case when band.hi is not null and p.price between band.lo and band.hi then 1 else 0 end as score,
      p.eco_score
    from products p
    left join cats c on c.category_id = p.category_id
    left join together t on t.product_id = p.id
    cross join band
    where p.status = 'approved' and p.stock > 0 and p.id not in (select product_id from seeds)
  ),
  top as (
    select p, score, eco_score from cand where score > 0
    order by score desc, eco_score desc
    limit least(greatest(coalesce(p_limit, 12), 1), 30)
  ),
  -- "Because you liked …": the two most recently added seeds, each with products like it
  recent as (select s.added, p from seeds s join products p on p.id = s.product_id where p.status = 'approved' order by s.added desc limit 2),
  because as (
    select r.added_rank, r.p as seed,
      (select jsonb_agg(public._product_json(x.q) order by x.sc desc, x.eco desc) from (
         select q, eco_score as eco,
           (q.category_id = (r.p).category_id)::int * 2
           + (select count(*) from regexp_split_to_table(lower((r.p).materials), '[^a-z]+') w
              where length(w) >= 3 and w <> all(stop) and w = any(regexp_split_to_array(lower(q.materials), '[^a-z]+'))) * 2
           + 3 * coalesce((select count(*) from order_items a join order_items b on b.order_id = a.order_id
                           where a.product_id = (r.p).id and b.product_id = q.id), 0) as sc
         from products q
         where q.status = 'approved' and q.stock > 0 and q.id not in (select product_id from seeds)
         order by sc desc, q.eco_score desc
         limit 10
       ) x where x.sc > 0) as products
    from (select row_number() over (order by added desc) as added_rank, p from recent) r
  )
  select jsonb_build_object(
    'profile', jsonb_build_object(
      'categories', coalesce((select jsonb_agg(jsonb_build_object('id', category_id, 'weight', weight)) from cats), '[]'::jsonb),
      'materials', coalesce((select jsonb_agg(word order by word) from words), '[]'::jsonb),
      'quizCategories', coalesce(to_jsonb(pref.categories), '[]'::jsonb),
      'quizMaterials', coalesce(to_jsonb(pref.materials), '[]'::jsonb),
      'priceLow', (select round(lo::numeric, 2) from band),
      'priceHigh', (select round(hi::numeric, 2) from band)),
    'products', coalesce((select jsonb_agg(public._product_json(top.p) order by top.score desc, top.eco_score desc) from top), '[]'::jsonb),
    'because', coalesce((select jsonb_agg(jsonb_build_object('seed', public._product_json(b.seed), 'products', b.products) order by b.added_rank)
                         from because b where b.products is not null), '[]'::jsonb))
  into result;
  return result;
end $$;

create or replace function public.my_picks(p_limit int default 12) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  return public._picks_for((public._me()).id, p_limit);
end $$;

-- ---------- offer helpers ----------

/** Up to p_n products for an offer email: the buyer's taste picks, else the best-loved products. */
create or replace function public._offer_picks(p_user uuid, p_n int default 4) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare picks jsonb := coalesce(public._picks_for(p_user, p_n) -> 'products', '[]'::jsonb);
begin
  if jsonb_array_length(picks) > 0 then return picks; end if;
  return coalesce((select jsonb_agg(public._product_json(p) order by p.rating_count desc, p.eco_score desc)
                   from (select * from products where status = 'approved' and stock > 0
                         order by rating_count desc, eco_score desc, created_at desc limit p_n) p), '[]'::jsonb);
end $$;

/** True when the buyer is active and has not switched offer emails off. */
create or replace function public._offer_ok(p_user uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = p_user and is_active)
     and coalesce((select offer_emails from user_preferences where user_id = p_user), true)
$$;

/** The coupon as shown in an email, when this buyer can use it (on an order of at least its minimum); else null. */
create or replace function public._coupon_for(p_code text, p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c coupons;
begin
  select * into c from coupons where code = upper(trim(p_code));
  if c.code is null then return null; end if;
  begin
    perform public._coupon_discount(c.code, greatest(c.min_order, 1), p_user);
  exception when others then
    return null;
  end;
  return jsonb_build_object('code', c.code, 'title', c.title, 'description', c.description, 'minOrder', c.min_order);
end $$;

/** The coupon that saves this buyer the most on a given basket, with the saving; null when none applies. */
create or replace function public._best_coupon(p_user uuid, p_subtotal numeric) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  c coupons;
  d numeric;
  best jsonb;
  best_saving numeric := 0;
begin
  for c in select * from coupons where active and (expires_at is null or expires_at > now()) loop
    begin
      d := public._coupon_discount(c.code, p_subtotal, p_user);
    exception when others then
      continue;
    end;
    if d > best_saving then
      best_saving := d;
      best := jsonb_build_object('code', c.code, 'title', c.title, 'description', c.description, 'minOrder', c.min_order, 'saving', d);
    end if;
  end loop;
  return best;
end $$;

-- ---------- daily personalised offers ----------
create or replace function public.queue_offer_emails() returns int
language plpgsql security definer set search_path = public as $$
declare
  u profiles;
  n int := 0;
  cpn jsonb;
  items jsonb;
  sub numeric;
begin
  -- Welcome offer: signed up a week ago, no order yet, never sent one
  for u in
    select p.* from profiles p
    where p.is_active and p.created_at < now() - interval '7 days' and public._offer_ok(p.id)
      and not exists (select 1 from orders o where o.buyer_id = p.id and o.order_status <> 'cancelled')
      and not exists (select 1 from offer_log l where l.user_id = p.id and l.kind = 'welcome_offer')
  loop
    cpn := public._coupon_for('WELCOME10', u.id);
    continue when cpn is null;
    perform public._queue_email(u.email, 'welcome_offer', jsonb_build_object(
      'name', u.name, 'userId', u.id, 'coupon', cpn, 'products', public._offer_picks(u.id, 4)));
    insert into offer_log (user_id, kind) values (u.id, 'welcome_offer');
    n := n + 1;
  end loop;

  -- Wishlist nudge: saved, on sale and in stock for 3+ days, not bought since; at most every 14 days
  for u in
    select p.* from profiles p
    where p.is_active and public._offer_ok(p.id)
      and exists (select 1 from wishlist_items w join products pr on pr.id = w.product_id
                  where w.user_id = p.id and pr.status = 'approved' and pr.stock > 0 and w.created_at < now() - interval '3 days')
      and not exists (select 1 from offer_log l where l.user_id = p.id and l.kind = 'wishlist_nudge'
                      and l.created_at > now() - interval '14 days')
  loop
    select coalesce(jsonb_agg(public._product_json(x) order by x.price), '[]'::jsonb), coalesce(sum(x.price), 0)
    into items, sub
    from (
      select pr.* from wishlist_items w join products pr on pr.id = w.product_id
      where w.user_id = u.id and pr.status = 'approved' and pr.stock > 0
        and not exists (select 1 from orders o join order_items oi on oi.order_id = o.id
                        where o.buyer_id = u.id and o.order_status <> 'cancelled' and oi.product_id = pr.id and o.created_at > w.created_at)
      order by w.created_at desc limit 4
    ) x;
    continue when jsonb_array_length(items) = 0;
    perform public._queue_email(u.email, 'wishlist_nudge', jsonb_build_object(
      'name', u.name, 'userId', u.id, 'products', items, 'subtotal', sub, 'coupon', public._best_coupon(u.id, sub)));
    insert into offer_log (user_id, kind) values (u.id, 'wishlist_nudge');
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------- admin campaigns ----------
create or replace function public.admin_send_offer(p_subject text, p_message text, p_coupon text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._require_admin();
  v_code text := nullif(upper(trim(coalesce(p_coupon, ''))), '');
  camp offer_campaigns;
  u profiles;
  n int := 0;
begin
  if length(trim(coalesce(p_subject, ''))) < 3 then raise exception 'Give the offer a subject'; end if;
  if length(trim(coalesce(p_message, ''))) < 3 then raise exception 'Write a short message'; end if;
  if length(trim(p_subject)) > 120 then raise exception 'Subject can be up to 120 characters'; end if;
  if length(trim(p_message)) > 600 then raise exception 'Message can be up to 600 characters'; end if;
  if v_code is not null and not exists (select 1 from coupons c where c.code = v_code and c.active and (c.expires_at is null or c.expires_at > now())) then
    raise exception 'Coupon % is not active', v_code;
  end if;
  insert into offer_campaigns (subject, message, coupon_code, created_by) values (trim(p_subject), trim(p_message), v_code, me.id)
  returning * into camp;
  for u in select p.* from profiles p where p.is_active and p.role <> 'admin' and public._offer_ok(p.id) loop
    perform public._queue_email(u.email, 'offer_campaign', jsonb_build_object(
      'name', u.name, 'userId', u.id, 'subject', camp.subject, 'message', camp.message,
      -- A coupon this buyer can't use (e.g. first-order only for a repeat buyer) is left out of their email
      'coupon', case when v_code is null then null else public._coupon_for(v_code, u.id) end,
      'products', public._offer_picks(u.id, 4)));
    insert into offer_log (user_id, kind, campaign_id) values (u.id, 'offer_campaign', camp.id);
    n := n + 1;
  end loop;
  update offer_campaigns set recipients = n where id = camp.id returning * into camp;
  return jsonb_build_object('campaign', jsonb_build_object('_id', camp.id, 'subject', camp.subject, 'recipients', camp.recipients));
end $$;

create or replace function public.admin_offer_campaigns() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  return jsonb_build_object('campaigns', coalesce((
    select jsonb_agg(jsonb_build_object('_id', c.id, 'subject', c.subject, 'message', c.message, 'coupon', c.coupon_code,
                                        'recipients', c.recipients, 'createdAt', c.created_at) order by c.created_at desc)
    from (select * from offer_campaigns order by created_at desc limit 20) c), '[]'::jsonb),
    'coupons', coalesce((select jsonb_agg(jsonb_build_object('code', code, 'title', title) order by min_order, code)
                         from coupons where active and (expires_at is null or expires_at > now())), '[]'::jsonb),
    'audience', (select count(*) from profiles p where p.is_active and p.role <> 'admin' and public._offer_ok(p.id)));
end $$;

-- ---------- consent ----------
create or replace function public.set_offer_emails(p_on boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me profiles := public._me();
begin
  insert into user_preferences (user_id, offer_emails) values (me.id, coalesce(p_on, true))
  on conflict (user_id) do update set offer_emails = excluded.offer_emails, updated_at = now();
  return jsonb_build_object('offerEmails', coalesce(p_on, true));
end $$;

/** Called by the unsubscribe Edge Function after it checks the link's signature. */
create or replace function public.unsubscribe_offers(p_user uuid) returns void
language sql security definer set search_path = public as $$
  insert into user_preferences (user_id, offer_emails) values (p_user, false)
  on conflict (user_id) do update set offer_emails = false, updated_at = now()
$$;

-- The inbox also reports the offer-email switch
create or replace function public.my_notifications(p_limit int default 50) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare me profiles := public._me();
begin
  return jsonb_build_object(
    'unread', (select count(*) from notifications where user_id = me.id and read_at is null),
    'emailReminders', coalesce((select email_reminders from user_preferences where user_id = me.id), true),
    'offerEmails', coalesce((select offer_emails from user_preferences where user_id = me.id), true),
    'notifications', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', n.id, 'kind', n.kind, 'title', n.title, 'body', n.body, 'createdAt', n.created_at, 'read', n.read_at is not null,
        'product', (select public._product_json(p) from products p where p.id = n.product_id)) order by n.created_at desc)
      from (select * from notifications where user_id = me.id order by created_at desc limit least(greatest(coalesce(p_limit, 50), 1), 100)) n
    ), '[]'::jsonb));
end $$;

-- ---------- permissions ----------
revoke execute on function public._picks_for(uuid, int), public._offer_picks(uuid, int), public._offer_ok(uuid),
  public._coupon_for(text, uuid), public._best_coupon(uuid, numeric), public.queue_offer_emails(),
  public.unsubscribe_offers(uuid) from public, anon, authenticated;
revoke execute on function public.admin_send_offer(text, text, text), public.admin_offer_campaigns(),
  public.set_offer_emails(boolean) from public, anon;
grant execute on function public.admin_send_offer(text, text, text), public.admin_offer_campaigns(),
  public.set_offer_emails(boolean) to authenticated;
grant execute on function public.queue_offer_emails(), public.unsubscribe_offers(uuid) to service_role;

-- Daily personalised offers at 11:00 IST (05:30 UTC), only where pg_cron exists (i.e. on Supabase)
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'ecora-offer-emails';
    perform cron.schedule('ecora-offer-emails', '30 5 * * *', 'select public.queue_offer_emails()');
  end if;
end $$;
