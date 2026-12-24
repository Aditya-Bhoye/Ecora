-- Personalization round 1: the taste quiz (explicit preferences), richer picks with "because you liked"
-- rows, and the buyer's eco journey built from their real orders.

-- ---------- preferences (taste quiz) ----------
create table if not exists public.user_preferences (
  user_id      uuid primary key references public.profiles (id) on delete cascade,
  categories   uuid[] not null default '{}',
  materials    text[] not null default '{}',
  budget       numeric(10, 2) check (budget is null or budget > 0),
  completed_at timestamptz,
  skipped_at   timestamptz,
  updated_at   timestamptz not null default now()
);
alter table public.user_preferences enable row level security;

create or replace function public._preferences_json(p public.user_preferences) returns jsonb
language sql stable as $$
  select jsonb_build_object(
    'categories', coalesce(to_jsonb(p.categories), '[]'::jsonb),
    'materials', coalesce(to_jsonb(p.materials), '[]'::jsonb),
    'budget', p.budget,
    'completedAt', p.completed_at,
    'skippedAt', p.skipped_at)
$$;

create or replace function public.get_preferences() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  me profiles := public._me();
  p user_preferences;
begin
  select * into p from user_preferences where user_id = me.id;
  return jsonb_build_object('preferences', case when p.user_id is null then null else public._preferences_json(p) end);
end $$;

/** Saves the quiz answers, or records that the quiz was skipped (so it is not asked again). */
create or replace function public.save_preferences(
  p_categories uuid[] default '{}', p_materials text[] default '{}', p_budget numeric default null, p_skipped boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._me();
  mats text[] := coalesce((select array_agg(distinct lower(trim(m))) from unnest(coalesce(p_materials, '{}')) m where trim(m) <> ''), '{}');
  cats uuid[] := coalesce((select array_agg(distinct c) from unnest(coalesce(p_categories, '{}')) c where c in (select id from categories)), '{}');
  p user_preferences;
begin
  insert into user_preferences (user_id, categories, materials, budget, completed_at, skipped_at, updated_at)
  values (me.id,
          case when p_skipped then '{}' else cats end,
          case when p_skipped then '{}' else mats end,
          case when p_skipped then null else p_budget end,
          case when p_skipped then null else now() end,
          case when p_skipped then now() else null end,
          now())
  on conflict (user_id) do update set
    categories   = case when p_skipped then user_preferences.categories else excluded.categories end,
    materials    = case when p_skipped then user_preferences.materials else excluded.materials end,
    budget       = case when p_skipped then user_preferences.budget else excluded.budget end,
    completed_at = case when p_skipped then user_preferences.completed_at else now() end,
    skipped_at   = case when p_skipped then coalesce(user_preferences.skipped_at, now()) else user_preferences.skipped_at end,
    updated_at   = now()
  returning * into p;
  return jsonb_build_object('preferences', public._preferences_json(p));
end $$;

-- ---------- picks: bag + wishlist + quiz ----------
/**
 * The caller's taste profile, up to p_limit products that fit it, and up to two "because you liked"
 * rows for their most recently added bag or wishlist items.
 * Seeds: cart items (weight 3) and wishlist items (weight 2). Quiz categories add 2 to their weight and
 * quiz materials join the material words. A candidate scores
 *   + its category's weight
 *   + 2 per material word it shares with the seeds or the quiz
 *   + 3 per order in which it was bought together with a seed
 *   + 1 inside the price band (0.6x to 1.6x the seeds' median price, or up to the quiz budget)
 * and eco score breaks ties. Seeds themselves are never picked.
 */
create or replace function public.my_picks(p_limit int default 12) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  me profiles := public._me();
  stop text[] := array['and', 'with', 'the', 'for', 'from', 'natural', 'organic', 'pure', 'made', 'food', 'grade', 'free', 'based'];
  pref user_preferences;
  result jsonb;
begin
  select * into pref from user_preferences where user_id = me.id;
  with seeds as (
    select product_id, max(w) as w, max(added) as added from (
      select product_id, 3 as w, created_at as added from cart_items where user_id = me.id
      union all
      select product_id, 2, created_at from wishlist_items where user_id = me.id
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

-- ---------- eco journey ----------
/**
 * What the buyer has really bought: counted from their orders that are not cancelled and are either
 * cash on delivery or paid, using each product's declared eco attributes.
 */
create or replace function public.my_eco_journey() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  me profiles := public._me();
  result jsonb;
begin
  with o as (
    select id, created_at from orders
    where buyer_id = me.id and order_status <> 'cancelled' and (payment_method = 'cod' or payment_status = 'paid')
  ),
  li as (
    select oi.qty, p.category_id, p.plastic_free, p.biodegradable, p.locally_made, p.recyclable, p.carbon_footprint_kg
    from order_items oi join o on o.id = oi.order_id left join products p on p.id = oi.product_id
  )
  select jsonb_build_object(
    'orders', (select count(*) from o),
    'items', coalesce((select sum(qty) from li), 0),
    'plasticFree', coalesce((select sum(qty) from li where plastic_free), 0),
    'biodegradable', coalesce((select sum(qty) from li where biodegradable), 0),
    'locallyMade', coalesce((select sum(qty) from li where locally_made), 0),
    'recyclable', coalesce((select sum(qty) from li where recyclable), 0),
    'carbonKg', (select round(sum(qty * carbon_footprint_kg)::numeric, 2) from li where carbon_footprint_kg is not null),
    'categoriesTried', (select count(distinct category_id) from li where category_id is not null),
    'categoriesTotal', (select count(distinct category_id) from products where status = 'approved'),
    'firstOrderAt', (select min(created_at) from o),
    'memberSince', me.created_at)
  into result;
  return jsonb_build_object('journey', result);
end $$;

revoke execute on function public._preferences_json(public.user_preferences) from public, anon, authenticated;
revoke execute on function public.get_preferences(), public.save_preferences(uuid[], text[], numeric, boolean),
  public.my_eco_journey() from public, anon;
grant execute on function public.get_preferences(), public.save_preferences(uuid[], text[], numeric, boolean),
  public.my_eco_journey() to authenticated;
