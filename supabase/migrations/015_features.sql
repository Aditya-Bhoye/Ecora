-- New features: Ask Ecora (AI assistant quota), gift finder + gift note, and smart search
-- (typo-tolerant suggestions and search fallback).

-- ---------- Ask Ecora: daily message quota per buyer (keeps AI cost in check) ----------
create table if not exists public.ai_usage (
  user_id uuid not null references public.profiles (id) on delete cascade,
  day     date not null default current_date,
  count   int not null default 0,
  primary key (user_id, day)
);
alter table public.ai_usage enable row level security;

/** Takes one message from today's allowance; false when the buyer has used it up. Called by the ask-ecora function only. */
create or replace function public.ai_take_quota(p_user uuid, p_limit int default 25) returns boolean
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into ai_usage (user_id, day, count) values (p_user, current_date, 1)
  on conflict (user_id, day) do update set count = ai_usage.count + 1
  returning count into n;
  if n > p_limit then
    update ai_usage set count = count - 1 where user_id = p_user and day = current_date;
    return false;
  end if;
  return true;
end $$;
revoke execute on function public.ai_take_quota(uuid, int) from public, anon, authenticated;

-- ---------- gift note on orders ----------
alter table public.orders add column if not exists is_gift boolean not null default false;
alter table public.orders add column if not exists gift_note text check (gift_note is null or length(gift_note) <= 200);

create or replace function public._order_json(o public.orders, only_seller uuid default null) returns jsonb
language sql stable security definer set search_path = public as $$
  with lines as (
    select i.* from order_items i where i.order_id = o.id and (only_seller is null or i.seller_id = only_seller)
  )
  select jsonb_build_object(
    '_id', o.id,
    'buyer', jsonb_build_object('_id', b.id, 'name', b.name, 'email', b.email, 'phone', b.phone),
    'items', coalesce((select jsonb_agg(jsonb_build_object('product', l.product_id, 'seller', l.seller_id, 'title', l.title,
                       'image', l.image, 'price', l.price, 'qty', l.qty) order by l.id) from lines l), '[]'::jsonb),
    'shippingAddress', o.shipping_address,
    'amounts', jsonb_build_object('subtotal', o.subtotal, 'shipping', o.shipping, 'discount', o.discount,
                                  'coupon', o.coupon_code, 'total', o.total),
    'paymentMethod', o.payment_method,
    'payment', jsonb_build_object('status', o.payment_status, 'providerOrderId', o.provider_order_id,
               'paymentId', o.payment_id, 'refundId', o.refund_id, 'paidAt', o.paid_at),
    'orderStatus', o.order_status,
    'statusHistory', o.status_history,
    'gift', o.is_gift, 'giftNote', o.gift_note,
    'createdAt', o.created_at, 'updatedAt', o.updated_at)
    || case when only_seller is null then '{}'::jsonb
            else jsonb_build_object('sellerTotal', (select coalesce(sum(l.price * l.qty), 0) from lines l)) end
  from profiles b where b.id = o.buyer_id
$$;

-- place_order gains the gift flag and note (replaces the 4-argument version)
drop function if exists public.place_order(uuid, text, jsonb, text);
create or replace function public.place_order(p_address_id uuid, p_payment_method text, p_items jsonb default null, p_coupon text default null,
                                              p_gift boolean default false, p_gift_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._me();
  a addresses;
  from_cart boolean := p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0;
  line record;
  sub numeric := 0;
  disc numeric := 0;
  code text := nullif(upper(trim(coalesce(p_coupon, ''))), '');
  note text := nullif(trim(coalesce(p_gift_note, '')), '');
  o orders;
begin
  if p_payment_method not in ('online', 'cod') then raise exception 'Invalid payment method'; end if;
  if note is not null and length(note) > 200 then raise exception 'Gift note can be up to 200 characters'; end if;
  select * into a from addresses where id = p_address_id and user_id = me.id;
  if a.id is null then raise exception 'Please select a delivery address'; end if;

  create temp table _lines (product_id uuid primary key, qty int) on commit drop;
  if from_cart then
    insert into _lines select product_id, qty from cart_items where user_id = me.id;
  else
    insert into _lines
    select (x ->> 'productId')::uuid, sum(greatest(coalesce((x ->> 'qty')::int, 1), 1))
    from jsonb_array_elements(p_items) x group by 1;
  end if;
  if not exists (select 1 from _lines) then raise exception 'Your cart is empty'; end if;

  -- Lock the product rows (in a stable order, so concurrent orders can't deadlock or oversell)
  perform 1 from products where id in (select product_id from _lines) order by id for update;
  for line in
    select l.product_id, l.qty, p.id as pid, p.title, p.stock, p.price, p.status
    from _lines l left join products p on p.id = l.product_id
    order by l.product_id
  loop
    if line.pid is null or line.status <> 'approved' then raise exception 'Some items are no longer available'; end if;
    if line.stock < line.qty then raise exception 'Only % of "%" left in stock', line.stock, line.title; end if;
    sub := sub + line.price * line.qty;
  end loop;

  if code is not null then disc := public._coupon_discount(code, sub, me.id); end if;

  insert into orders (buyer_id, shipping_address, subtotal, shipping, discount, coupon_code, total, payment_method, stock_reserved,
                      from_cart, order_status, status_history, is_gift, gift_note)
  values (me.id,
          jsonb_build_object('fullName', a.full_name, 'phone', a.phone, 'line1', a.line1, 'line2', coalesce(a.line2, ''),
                             'city', a.city, 'state', a.state, 'pincode', a.pincode),
          sub, public._shipping_for(sub), disc, case when disc > 0 then code end, sub - disc + public._shipping_for(sub),
          p_payment_method, true, from_cart,
          'placed', jsonb_build_array(jsonb_build_object('status', 'placed', 'at', now())),
          coalesce(p_gift, false), case when coalesce(p_gift, false) then note end)
  returning * into o;

  insert into order_items (order_id, product_id, seller_id, title, image, price, qty)
  select o.id, p.id, p.seller_id, p.title, p.images[1], p.price, l.qty
  from _lines l join products p on p.id = l.product_id order by l.product_id;

  update products p set stock = p.stock - l.qty from _lines l where p.id = l.product_id;

  -- COD orders are final right away; online orders clear the cart once paid
  if p_payment_method = 'cod' and from_cart then delete from cart_items where user_id = me.id; end if;
  return jsonb_build_object('order', public._order_json(o));
end $$;
revoke execute on function public.place_order(uuid, text, jsonb, text, boolean, text) from public, anon;
grant execute on function public.place_order(uuid, text, jsonb, text, boolean, text) to authenticated;

-- ---------- gift finder ----------
/**
 * Gift picks in the given categories (slugs) within budget, best first (rating weighted by how many
 * rated it, then eco score), plus up to 3 ready-made gift sets: 2-3 items from different categories whose
 * total stays within the budget.
 */
create or replace function public.gift_ideas(p_categories text[] default null, p_max_price numeric default null, p_limit int default 12)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  picks products[];
  scores numeric[];
  cats uuid[];
  sets jsonb := '[]'::jsonb;
  used text[] := '{}';
  i int; j int;
  members products[];
  member_cats uuid[];
  total numeric;
  key text;
begin
  select array_agg(x.p order by x.sc desc), array_agg(x.sc order by x.sc desc), array_agg((x.p).category_id order by x.sc desc)
  into picks, scores, cats
  from (
    select p, p.rating_avg * ln(1 + p.rating_count) + p.eco_score / 25.0 + (p.price <= coalesce(p_max_price, p.price) * 0.7)::int * 0.3 as sc
    from products p join categories c on c.id = p.category_id
    where p.status = 'approved' and p.stock > 0
      and (p_categories is null or cardinality(p_categories) = 0 or c.slug = any(p_categories))
      and (p_max_price is null or p.price <= p_max_price)
    limit 200
  ) x;
  if picks is null then return jsonb_build_object('products', '[]'::jsonb, 'sets', '[]'::jsonb); end if;

  -- Gift sets: start from each of the top picks, add the best items from other categories that still fit the budget
  if p_max_price is not null then
    for i in 1 .. least(array_length(picks, 1), 6) loop
      exit when jsonb_array_length(sets) >= 3;
      members := array[picks[i]];
      member_cats := array[cats[i]];
      total := (picks[i]).price;
      for j in 1 .. array_length(picks, 1) loop
        exit when array_length(members, 1) >= 3;
        continue when j = i or cats[j] = any(member_cats) or total + (picks[j]).price > p_max_price;
        members := members || picks[j];
        member_cats := member_cats || cats[j];
        total := total + (picks[j]).price;
      end loop;
      continue when array_length(members, 1) < 2;
      select string_agg(m.id::text, ',' order by m.id) into key from unnest(members) m;
      continue when key = any(used);
      used := used || key;
      sets := sets || jsonb_build_object(
        'items', (select jsonb_agg(public._product_json(m)) from unnest(members) m),
        'total', total);
    end loop;
  end if;

  return jsonb_build_object(
    'products', (select jsonb_agg(public._product_json(picks[k]) order by k) from generate_series(1, least(array_length(picks, 1), greatest(coalesce(p_limit, 12), 1))) k),
    'sets', sets);
end $$;
revoke execute on function public.gift_ideas(text[], numeric, int) from public, anon;
grant execute on function public.gift_ideas(text[], numeric, int) to authenticated;

-- ---------- smart search ----------
create extension if not exists pg_trgm with schema extensions;

/**
 * Search-as-you-type: up to 8 suggestions (products, categories, materials) for what has been typed, and a
 * "did you mean" spelling fix (e.g. "bambu" -> "bamboo") when nothing matches directly.
 */
create or replace function public.search_suggest(p_q text) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare
  q text := lower(trim(coalesce(p_q, '')));
  out jsonb;
  fix text;
begin
  if length(q) < 2 then return jsonb_build_object('suggestions', '[]'::jsonb, 'didYouMean', null); end if;
  with words as (
    select distinct w from products p, regexp_split_to_table(lower(p.materials || ' ' || p.title), '[^a-z]+') w
    where p.status = 'approved' and length(w) >= 3
  ),
  s as (
    (select 'category' as kind, c.name as text, c.slug as ref, 0 as rank from categories c where lower(c.name) like q || '%' or lower(c.name) like '% ' || q || '%' limit 2)
    union all
    (select 'material', initcap(w), w, 1 from words where w like q || '%' order by length(w) limit 3)
    union all
    (select 'product', p.title, p.id::text, 2 from products p
     where p.status = 'approved' and (lower(p.title) like q || '%' or lower(p.title) like '% ' || q || '%')
     order by p.rating_count desc, p.title limit 5)
  )
  select coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'text', text, 'ref', ref) order by rank), '[]'::jsonb) into out
  from (select * from s limit 8) x;

  if jsonb_array_length(out) = 0 then
    select w into fix from (
      select distinct w from products p, regexp_split_to_table(lower(p.materials || ' ' || p.title), '[^a-z]+') w
      where p.status = 'approved' and length(w) >= 3
      union select lower(name) from categories
    ) t(w)
    where similarity(w, q) >= 0.3
    order by similarity(w, q) desc, length(w)
    limit 1;
  end if;
  return jsonb_build_object('suggestions', out, 'didYouMean', fix);
end $$;
revoke execute on function public.search_suggest(text) from public;
grant execute on function public.search_suggest(text) to anon, authenticated;

/** Product search; when the text matches nothing as typed, falls back to close spellings ("bambu" finds bamboo). */
create or replace function public.list_products(
  p_q text default null, p_category text default null, p_min_price numeric default null, p_max_price numeric default null,
  p_min_eco int default null, p_sort text default 'newest', p_page int default 1, p_limit int default 20)
returns jsonb language sql stable security definer set search_path = public, extensions as $$
  with opts as (
    select least(greatest(coalesce(p_limit, 20), 1), 50) as lim, greatest(coalesce(p_page, 1), 1) as pg, nullif(trim(p_q), '') as q
  ),
  -- Does the text match anything as typed? If not, search by similar spelling instead
  direct as (
    select opts.q is null or exists (
      select 1 from products p where p.status = 'approved'
        and (p.title ilike '%' || opts.q || '%' or p.description ilike '%' || opts.q || '%' or p.materials ilike '%' || opts.q || '%')
    ) as found
    from opts
  ),
  hits as (
    select p,
      row_number() over (order by
        case when not d.found then word_similarity(lower(opts.q), lower(p.title || ' ' || p.materials)) end desc nulls last,
        case when p_sort = 'price_asc' then p.price end asc,
        case when p_sort = 'price_desc' then p.price end desc,
        case when p_sort = 'eco' then p.eco_score end desc,
        case when p_sort = 'rating' then p.rating_avg end desc,
        case when p_sort = 'rating' then p.rating_count end desc,
        p.created_at desc) as ord,
      count(*) over () as total
    from products p join categories c on c.id = p.category_id, opts, direct d
    where p.status = 'approved'
      and (opts.q is null
           or (d.found and (p.title ilike '%' || opts.q || '%' or p.description ilike '%' || opts.q || '%'
                            or p.materials ilike '%' || opts.q || '%'))
           or (not d.found and word_similarity(lower(opts.q), lower(p.title || ' ' || p.materials)) >= 0.5))
      and (p_category is null or c.slug = p_category or c.id::text = p_category)
      and (p_min_price is null or p.price >= p_min_price)
      and (p_max_price is null or p.price <= p_max_price)
      and (p_min_eco is null or p.eco_score >= p_min_eco)
  )
  select jsonb_build_object(
    'products', coalesce((select jsonb_agg(public._product_json(h.p) order by h.ord) from hits h
                          where h.ord > (opts.pg - 1) * opts.lim and h.ord <= opts.pg * opts.lim), '[]'::jsonb),
    'page', opts.pg,
    'pages', coalesce((select ceil(max(h.total)::numeric / opts.lim)::int from hits h), 0),
    'total', coalesce((select max(h.total) from hits h), 0),
    'fuzzy', not (select found from direct))
  from opts
$$;
