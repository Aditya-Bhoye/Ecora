-- Order fixes:
--   1. Unpaid online orders expire (default 30 minutes), so abandoned checkouts give their stock back.
--   2. A payment that lands after the order was cancelled is recorded and flagged for a refund
--      (the Edge Functions refund it through Cashfree, then call mark_order_refunded).
--   3. Sellers only see their own lines of an order, and can only change an order whose items are all
--      theirs. Orders mixing several sellers are handled by an admin.

-- ---------- 1. unpaid online orders expire ----------
insert into public.app_settings (key, value) values ('unpaid_order_expiry', '30 minutes') on conflict do nothing;

/** Cancels online orders still unpaid after the expiry window and releases their stock. Run by pg_cron. */
create or replace function public.expire_unpaid_orders() returns int
language plpgsql security definer set search_path = public as $$
declare
  ttl interval := coalesce((select value from app_settings where key = 'unpaid_order_expiry'), '30 minutes')::interval;
  o orders;
  n int := 0;
begin
  for o in
    select * from orders
    where payment_method = 'online' and payment_status in ('pending', 'failed') and order_status = 'placed'
      and created_at < now() - ttl
    order by created_at
    for update skip locked
  loop
    perform public._cancel(o, null);
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------- 2. payments that arrive after a cancel ----------

/**
 * Marks an online order paid and confirmed; idempotent. If the order was cancelled first (expired, or the
 * buyer cancelled while paying), the payment is still recorded and refundNeeded tells the caller to refund it.
 */
create or replace function public.mark_order_paid(p_order_id uuid, p_payment_id text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o orders;
begin
  select * into o from orders where id = p_order_id for update;
  if o.id is null then raise exception 'Order not found'; end if;
  if o.payment_status in ('pending', 'failed') then
    update orders set payment_status = 'paid', payment_id = p_payment_id, paid_at = now() where id = o.id;
    if o.order_status <> 'cancelled' then
      perform public._set_status(o.id, 'confirmed');
      if o.from_cart then delete from cart_items where user_id = o.buyer_id; end if;
    end if;
  end if;
  select * into o from orders where id = p_order_id;
  return jsonb_build_object('order', public._order_json(o),
                            'refundNeeded', o.order_status = 'cancelled' and o.payment_status = 'paid');
end $$;

/** Records the refund of a payment that arrived after the order was cancelled. */
create or replace function public.mark_order_refunded(p_order_id uuid, p_refund_id text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o orders;
begin
  update orders set payment_status = 'refunded', refund_id = p_refund_id
  where id = p_order_id and order_status = 'cancelled' and payment_status = 'paid'
  returning * into o;
  if o.id is null then select * into o from orders where id = p_order_id; end if;
  if o.id is null then raise exception 'Order not found'; end if;
  return jsonb_build_object('order', public._order_json(o));
end $$;

-- Emails: no "confirmed" mail for a payment on a cancelled order; its refund sends a cancellation mail
-- (which mentions the refund)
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
    elsif old.order_status = 'cancelled' and new.payment_status = 'refunded' and old.payment_status = 'paid' then
      kind := 'order_cancelled';
    end if;
  end if;
  if kind is not null then
    -- Only the order id is stored; claim_emails() attaches the full order (items, totals) at send time
    perform public._queue_email(buyer.email, kind, jsonb_build_object('orderId', new.id, 'name', buyer.name));
  end if;
  return new;
end $$;

-- ---------- 3. orders with several sellers ----------

/** True when every item of the order belongs to this seller. */
create or replace function public._sole_seller(p_order uuid, p_seller uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from order_items where order_id = p_order and seller_id = p_seller)
     and not exists (select 1 from order_items where order_id = p_order and seller_id <> p_seller)
$$;

-- The seller view (only_seller set) also says whether other sellers have items in the order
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
            else jsonb_build_object(
              'sellerTotal', (select coalesce(sum(l.price * l.qty), 0) from lines l),
              'otherSellers', exists (select 1 from order_items i where i.order_id = o.id and i.seller_id <> only_seller)) end
  from profiles b where b.id = o.buyer_id
$$;

-- Buyers and admins see the whole order; a seller sees only their own lines
create or replace function public.get_order(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._me();
  o orders;
begin
  select * into o from orders where id = p_id;
  if o.id is null then raise exception 'Order not found'; end if;
  if o.buyer_id = me.id or me.role = 'admin' then
    return jsonb_build_object('order', public._order_json(o));
  end if;
  if exists (select 1 from order_items i where i.order_id = o.id and i.seller_id = me.id) then
    return jsonb_build_object('order', public._order_json(o, me.id));
  end if;
  raise exception 'Order not found';
end $$;

-- Who may cancel: the buyer (placed/confirmed only), the seller of all its items, or an admin
create or replace function public._check_can_cancel(o orders, me profiles) returns void
language plpgsql security definer set search_path = public as $$
declare is_seller boolean := exists (select 1 from order_items i where i.order_id = o.id and i.seller_id = me.id);
begin
  if o.id is null then raise exception 'Order not found'; end if;
  if not (o.buyer_id = me.id or is_seller or me.role = 'admin') then raise exception 'Not your order'; end if;
  if o.buyer_id <> me.id and me.role <> 'admin' and not public._sole_seller(o.id, me.id) then
    raise exception 'This order also has items from other sellers. Ecora will update it.';
  end if;
  if o.order_status not in ('placed', 'confirmed') then raise exception 'Order cannot be cancelled once %', o.order_status; end if;
end $$;

create or replace function public.update_order_status(p_id uuid, p_status text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._require_seller();
  o orders;
  allowed text[];
begin
  select * into o from orders where id = p_id for update;
  if o.id is null then raise exception 'Order not found'; end if;
  if me.role <> 'admin' then
    if not exists (select 1 from order_items i where i.order_id = o.id and i.seller_id = me.id) then
      raise exception 'Not your order';
    end if;
    if not public._sole_seller(o.id, me.id) then
      raise exception 'This order also has items from other sellers. Ecora will update it.';
    end if;
  end if;
  if o.payment_method = 'online' and o.payment_status <> 'paid' and p_status <> 'cancelled' then
    raise exception 'Order is awaiting payment';
  end if;
  allowed := case o.order_status when 'placed' then array['confirmed', 'cancelled']
                                 when 'confirmed' then array['shipped', 'cancelled']
                                 when 'shipped' then array['delivered'] else array[]::text[] end;
  if not (p_status = any(allowed)) then raise exception 'Cannot move order from % to %', o.order_status, p_status; end if;

  if p_status = 'cancelled' then
    if o.payment_status = 'paid' and o.payment_method = 'online' then raise exception 'REFUND_REQUIRED'; end if;
    perform public._cancel(o, null);
  else
    -- Cash on delivery is collected when the order is delivered
    if p_status = 'delivered' and o.payment_method = 'cod' then
      update orders set payment_status = 'paid', paid_at = now() where id = o.id;
    end if;
    perform public._set_status(o.id, p_status);
  end if;
  select * into o from orders where id = p_id;
  return jsonb_build_object('order', public._order_json(o));
end $$;

-- ---------- permissions ----------
-- New functions are callable by PUBLIC by default; these are internal or for the service role only
revoke execute on function public.expire_unpaid_orders(), public.mark_order_refunded(uuid, text),
  public._sole_seller(uuid, uuid) from public, anon, authenticated;
grant execute on function public.mark_order_refunded(uuid, text) to service_role;

-- Expire unpaid orders every 5 minutes, only where pg_cron exists (i.e. on Supabase)
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'ecora-expire-unpaid-orders';
    perform cron.schedule('ecora-expire-unpaid-orders', '*/5 * * * *', 'select public.expire_unpaid_orders()');
  end if;
end $$;
