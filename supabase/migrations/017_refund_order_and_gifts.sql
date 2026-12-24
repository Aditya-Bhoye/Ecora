-- Follow-ups:
--   1. Cancelling a paid online order now cancels first (inside the database, with the order locked and the
--      permission and status re-checked) and refunds after. Before, the money was refunded before the
--      database check, so an order shipped in between could end up refunded but still shipped.
--      Between the two steps the order is "cancelled, payment paid" = refund pending (as in 016).
--   2. gift_ideas picks the best 200 candidates, not an arbitrary 200.

-- ---------- 1. cancel first, refund after ----------

-- Releases stock and marks the order cancelled. A paid order becomes refunded only when a refund id is given;
-- without one it stays paid until mark_order_refunded records the refund.
create or replace function public._cancel(o orders, p_refund_id text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if o.stock_reserved then
    update products p set stock = p.stock + i.qty from order_items i where i.order_id = o.id and i.product_id = p.id;
  end if;
  update orders set stock_reserved = false,
    payment_status = case when payment_status = 'paid' and p_refund_id is not null then 'refunded' else payment_status end,
    refund_id = coalesce(p_refund_id, refund_id)
  where id = o.id;
  perform public._set_status(o.id, 'cancelled');
end $$;

-- Emails: the cancellation email already covers a refund of money paid before the cancel (it says the refund
-- is on its way), so only a payment that arrived after the cancel gets a second "refunded" email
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
    if new.payment_method = 'online' and new.payment_status = 'paid' and old.payment_status <> 'paid'
       and new.order_status <> 'cancelled' then
      kind := 'order_confirmed';
    elsif new.order_status <> old.order_status and new.order_status in ('shipped', 'delivered', 'cancelled') then
      kind := 'order_' || new.order_status;
    elsif old.order_status = 'cancelled' and new.payment_status = 'refunded' and old.payment_status = 'paid'
          and new.paid_at > (select max((h ->> 'at')::timestamptz) from jsonb_array_elements(new.status_history) h
                             where h ->> 'status' = 'cancelled') then
      kind := 'order_cancelled';
    end if;
  end if;
  if kind is not null then
    -- Only the order id is stored; claim_emails() attaches the full order (items, totals) at send time
    perform public._queue_email(buyer.email, kind, jsonb_build_object('orderId', new.id, 'name', buyer.name));
  end if;
  return new;
end $$;

-- ---------- 2. gift finder: best candidates first ----------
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
    order by sc desc, p.id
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
