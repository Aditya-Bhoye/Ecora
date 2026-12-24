-- Coupons (checked and applied on the server when the order is placed) and product suggestions
-- ("frequently bought together", "similar products").

-- ---------- coupons ----------
create table if not exists public.coupons (
  code             text primary key check (code = upper(code) and length(code) between 3 and 20),
  title            text not null,
  description      text not null default '',
  kind             text not null check (kind in ('percent', 'flat')),
  value            numeric(10, 2) not null check (value > 0),
  min_order        numeric(10, 2) not null default 0,
  max_discount     numeric(10, 2),
  first_order_only boolean not null default false,
  active           boolean not null default true,
  expires_at       timestamptz,
  created_at       timestamptz not null default now()
);
alter table public.coupons enable row level security;

alter table public.orders add column if not exists discount numeric(10, 2) not null default 0;
alter table public.orders add column if not exists coupon_code text;

insert into public.coupons (code, title, description, kind, value, min_order, max_discount, first_order_only) values
  ('WELCOME10', '10% off your first order', 'Up to ₹150 off on your first Ecora order', 'percent', 10, 0, 150, true),
  ('ECO50', '₹50 off above ₹599', 'Flat ₹50 off on orders above ₹599', 'flat', 50, 599, null, false),
  ('GREEN15', '15% off above ₹999', 'Up to ₹300 off on orders above ₹999', 'percent', 15, 999, 300, false)
on conflict (code) do nothing;

/** Discount a coupon gives on a subtotal for a buyer; raises a readable error when it does not apply. */
create or replace function public._coupon_discount(p_code text, p_subtotal numeric, p_user uuid) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare
  c coupons;
  d numeric;
begin
  select * into c from coupons where code = upper(trim(p_code));
  if c.code is null or not c.active or (c.expires_at is not null and c.expires_at < now()) then
    raise exception 'This coupon is not valid';
  end if;
  if p_subtotal < c.min_order then
    raise exception 'Add ₹% more to use %', ceil(c.min_order - p_subtotal), c.code;
  end if;
  if c.first_order_only and exists (select 1 from orders where buyer_id = p_user and order_status <> 'cancelled') then
    raise exception '% is for your first order only', c.code;
  end if;
  d := case when c.kind = 'percent' then round(p_subtotal * c.value / 100) else c.value end;
  if c.max_discount is not null then d := least(d, c.max_discount); end if;
  return least(d, p_subtotal);
end $$;

/** Active coupons with what each would save on the given subtotal (null saving + reason when it does not apply). */
create or replace function public.list_coupons(p_subtotal numeric default 0) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  me profiles := public._me();
  c coupons;
  out jsonb := '[]'::jsonb;
  saving numeric;
  reason text;
begin
  for c in select * from coupons where active and (expires_at is null or expires_at > now()) order by min_order, code loop
    begin
      saving := public._coupon_discount(c.code, p_subtotal, me.id);
      reason := null;
    exception when others then
      saving := null;
      reason := sqlerrm;
    end;
    out := out || jsonb_build_object('code', c.code, 'title', c.title, 'description', c.description,
                                     'minOrder', c.min_order, 'saving', saving, 'reason', reason);
  end loop;
  return jsonb_build_object('coupons', out);
end $$;

create or replace function public.apply_coupon(p_code text, p_subtotal numeric) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare me profiles := public._me();
begin
  return jsonb_build_object('code', upper(trim(p_code)), 'discount', public._coupon_discount(p_code, p_subtotal, me.id));
end $$;

-- ---------- orders: discount in totals and in the order JSON ----------
drop function if exists public.place_order(uuid, text, jsonb);
create or replace function public.place_order(p_address_id uuid, p_payment_method text, p_items jsonb default null, p_coupon text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._me();
  a addresses;
  from_cart boolean := p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0;
  line record;
  sub numeric := 0;
  disc numeric := 0;
  code text := nullif(upper(trim(coalesce(p_coupon, ''))), '');
  o orders;
begin
  if p_payment_method not in ('online', 'cod') then raise exception 'Invalid payment method'; end if;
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
                      from_cart, order_status, status_history)
  values (me.id,
          jsonb_build_object('fullName', a.full_name, 'phone', a.phone, 'line1', a.line1, 'line2', coalesce(a.line2, ''),
                             'city', a.city, 'state', a.state, 'pincode', a.pincode),
          sub, public._shipping_for(sub), disc, case when disc > 0 then code end, sub - disc + public._shipping_for(sub),
          p_payment_method, true, from_cart,
          'placed', jsonb_build_array(jsonb_build_object('status', 'placed', 'at', now())))
  returning * into o;

  insert into order_items (order_id, product_id, seller_id, title, image, price, qty)
  select o.id, p.id, p.seller_id, p.title, p.images[1], p.price, l.qty
  from _lines l join products p on p.id = l.product_id order by l.product_id;

  update products p set stock = p.stock - l.qty from _lines l where p.id = l.product_id;

  -- COD orders are final right away; online orders clear the cart once paid
  if p_payment_method = 'cod' and from_cart then delete from cart_items where user_id = me.id; end if;
  return jsonb_build_object('order', public._order_json(o));
end $$;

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
    'createdAt', o.created_at, 'updatedAt', o.updated_at)
    || case when only_seller is null then '{}'::jsonb
            else jsonb_build_object('sellerTotal', (select coalesce(sum(l.price * l.qty), 0) from lines l)) end
  from profiles b where b.id = o.buyer_id
$$;

-- ---------- suggestions ----------
/**
 * together: products bought in the same orders as this one, topped up from the same category until there is
 * order history; similar: the rest of the category, closest in price first.
 */
create or replace function public.product_suggestions(p_id uuid, p_limit int default 8) returns jsonb
language sql stable security definer set search_path = public as $$
  with me as (select * from products where id = p_id),
  bought as (
    select oi2.product_id, count(*) as n
    from order_items oi1 join order_items oi2 on oi2.order_id = oi1.order_id and oi2.product_id <> oi1.product_id
    where oi1.product_id = p_id group by 1
  ),
  together as (
    select p, coalesce(b.n, 0) as n, md5(p.id::text || p_id::text) as shuffle
    from products p left join bought b on b.product_id = p.id, me
    where p.status = 'approved' and p.id <> p_id and p.stock > 0
    order by coalesce(b.n, 0) desc, (p.category_id = me.category_id) desc, md5(p.id::text || p_id::text)
    limit 2
  ),
  alike as (
    select p from products p, me
    where p.status = 'approved' and p.id <> p_id and p.category_id = me.category_id
      and p.id not in (select (t.p).id from together t)
    order by abs(p.price - me.price), p.created_at desc
    limit greatest(least(p_limit, 20), 1)
  )
  select jsonb_build_object(
    'together', coalesce((select jsonb_agg(public._product_json(t.p) order by t.n desc, t.shuffle) from together t), '[]'::jsonb),
    'similar', coalesce((select jsonb_agg(public._product_json(s.p)) from alike s), '[]'::jsonb))
$$;

-- New functions are callable by PUBLIC by default; open only what the app needs
revoke execute on function public._coupon_discount(text, numeric, uuid) from public, anon, authenticated;
revoke execute on function public.list_coupons(numeric), public.apply_coupon(text, numeric),
  public.place_order(uuid, text, jsonb, text), public.product_suggestions(uuid, int) from public, anon;
revoke execute on function public._order_json(public.orders, uuid) from public, anon, authenticated;
grant execute on function public.list_coupons(numeric), public.apply_coupon(text, numeric), public.place_order(uuid, text, jsonb, text)
  to authenticated;
grant execute on function public.product_suggestions(uuid, int) to anon, authenticated;
