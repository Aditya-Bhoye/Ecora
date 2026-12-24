-- Ecora shop API as Postgres functions, called by the app with supabase.rpc('<name>', {...}).
--
-- Tables stay locked (RLS on, no table policies). Every function below is SECURITY DEFINER and checks the caller
-- itself via auth.uid(), exactly like the old Express controllers did. Functions return JSON in the same shape
-- the Express API returned, so the app's models didn't change.
-- Functions starting with "_" are internal; mark_order_paid / cancel_order_tx are for Edge Functions only.

-- ---------- schema changes ----------

-- Payments move from Razorpay to Cashfree ("online")
alter table public.orders drop constraint if exists orders_payment_method_check;
alter table public.orders add constraint orders_payment_method_check check (payment_method in ('online', 'cod'));
do $$ begin
  if exists (select 1 from information_schema.columns where table_name = 'orders' and column_name = 'razorpay_order_id') then
    alter table public.orders rename column razorpay_order_id to provider_order_id;
    alter table public.orders rename column razorpay_payment_id to payment_id;
    alter table public.orders rename column razorpay_refund_id to refund_id;
  end if;
end $$;
alter table public.orders add column if not exists payment_session_id text;

alter table public.cart_items add column if not exists updated_at timestamptz not null default now();

-- Google accounts that get the admin role (replaces the ADMIN_EMAILS env var)
create table if not exists public.app_admins (email text primary key);
alter table public.app_admins enable row level security;
insert into public.app_admins (email) values ('ecora247@gmail.com') on conflict do nothing;

-- Eco score and MRP are always derived from the product's own fields
create or replace function public._product_derive() returns trigger language plpgsql as $$
begin
  new.eco_score := least(100,
      (case when new.recyclable then 15 else 0 end)
    + (case when new.biodegradable then 15 else 0 end)
    + (case when new.plastic_free then 15 else 0 end)
    + (case when new.locally_made then 10 else 0 end)
    + least(coalesce(cardinality(new.certifications), 0) * 10, 30)
    + (case when new.carbon_footprint_kg is null then 0 when new.carbon_footprint_kg <= 1 then 15
            when new.carbon_footprint_kg <= 5 then 8 else 0 end));
  if new.mrp is null or new.mrp < new.price then new.mrp := new.price; end if;
  return new;
end $$;
drop trigger if exists products_derive on public.products;
create trigger products_derive before insert or update on public.products
  for each row execute function public._product_derive();

create or replace function public._touch_cart() returns trigger language plpgsql as $$
begin new.updated_at := now(); return new; end $$;
drop trigger if exists cart_items_touch on public.cart_items;
create trigger cart_items_touch before update on public.cart_items for each row execute function public._touch_cart();

-- ---------- profiles ----------

-- Creates (or returns) the profile for an auth user; admins come from app_admins
create or replace function public._ensure_profile(p_uid uuid) returns public.profiles
language plpgsql security definer set search_path = public as $$
declare
  u auth.users;
  p public.profiles;
  is_admin boolean;
begin
  select * into p from profiles where id = p_uid;
  select * into u from auth.users where id = p_uid;
  if u.id is null then raise exception 'Account not found'; end if;
  is_admin := exists (select 1 from app_admins where lower(email) = lower(u.email));
  if p.id is null then
    insert into profiles (id, email, name, avatar_url, role)
    values (
      u.id,
      lower(u.email),
      coalesce(u.raw_user_meta_data ->> 'full_name', u.raw_user_meta_data ->> 'name', split_part(u.email, '@', 1)),
      coalesce(u.raw_user_meta_data ->> 'avatar_url', u.raw_user_meta_data ->> 'picture'),
      case when is_admin then 'admin' else 'buyer' end
    )
    on conflict (id) do update set email = excluded.email
    returning * into p;
  elsif is_admin and p.role <> 'admin' then
    update profiles set role = 'admin' where id = p.id returning * into p;
  end if;
  return p;
end $$;

create or replace function public._handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform public._ensure_profile(new.id);
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute function public._handle_new_user();

-- The signed-in caller's profile. Only Google sign-ins are accepted, and deactivated accounts are blocked.
create or replace function public._me() returns public.profiles
language plpgsql security definer set search_path = public as $$
declare
  p public.profiles;
  providers jsonb := coalesce(auth.jwt() -> 'app_metadata' -> 'providers', '[]'::jsonb);
begin
  if auth.uid() is null then raise exception 'Please sign in'; end if;
  if not (providers ? 'google' or auth.jwt() -> 'app_metadata' ->> 'provider' = 'google') then
    raise exception 'Please sign in with Google';
  end if;
  p := public._ensure_profile(auth.uid());
  if not p.is_active then raise exception 'Account is deactivated. Contact support.'; end if;
  return p;
end $$;

-- ---------- JSON shapes (same as the old API) ----------

create or replace function public._address_json(a public.addresses) returns jsonb language sql stable as $$
  select jsonb_build_object('_id', a.id, 'fullName', a.full_name, 'phone', a.phone, 'line1', a.line1,
    'line2', coalesce(a.line2, ''), 'city', a.city, 'state', a.state, 'pincode', a.pincode, 'isDefault', a.is_default)
$$;

create or replace function public._user_json(u public.profiles, with_addresses boolean default false) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    '_id', u.id, 'name', u.name, 'email', u.email, 'avatarUrl', u.avatar_url, 'role', u.role, 'phone', u.phone,
    'sellerInfo', jsonb_build_object('storeName', u.store_name, 'verified', u.seller_verified),
    'isActive', u.is_active, 'createdAt', u.created_at,
    'addresses', case when with_addresses then coalesce((
      select jsonb_agg(public._address_json(a) order by a.is_default desc, a.created_at)
      from addresses a where a.user_id = u.id), '[]'::jsonb) else '[]'::jsonb end)
$$;

create or replace function public._product_json(p public.products, with_email boolean default false) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    '_id', p.id,
    'seller', jsonb_build_object('_id', u.id, 'name', u.name, 'sellerInfo', jsonb_build_object('storeName', u.store_name))
              || case when with_email then jsonb_build_object('email', u.email) else '{}'::jsonb end,
    'category', jsonb_build_object('_id', c.id, 'name', c.name, 'slug', c.slug),
    'title', p.title, 'description', p.description, 'price', p.price, 'mrp', p.mrp, 'stock', p.stock,
    'images', to_jsonb(p.images),
    'ecoAttributes', jsonb_build_object(
      'materials', p.materials, 'certifications', to_jsonb(p.certifications), 'recyclable', p.recyclable,
      'biodegradable', p.biodegradable, 'plasticFree', p.plastic_free, 'locallyMade', p.locally_made,
      'carbonFootprintKg', p.carbon_footprint_kg),
    'ecoScore', p.eco_score, 'status', p.status, 'rejectionReason', p.rejection_reason,
    'ratingAvg', p.rating_avg, 'ratingCount', p.rating_count, 'createdAt', p.created_at, 'updatedAt', p.updated_at)
  from categories c, profiles u
  where c.id = p.category_id and u.id = p.seller_id
$$;

-- An order with buyer and items; with only_seller set, just that seller's lines plus their sellerTotal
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
    'amounts', jsonb_build_object('subtotal', o.subtotal, 'shipping', o.shipping, 'total', o.total),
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

create or replace function public._cart_json(p_user uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  with lines as (
    select ci.qty, p from cart_items ci join products p on p.id = ci.product_id
    where ci.user_id = p_user and p.status = 'approved'
    order by ci.created_at
  )
  select jsonb_build_object(
    'items', coalesce((select jsonb_agg(jsonb_build_object('product', public._product_json(l.p), 'qty', l.qty)) from lines l), '[]'::jsonb),
    'subtotal', coalesce((select sum((l.p).price * l.qty) from lines l), 0),
    'count', coalesce((select sum(l.qty) from lines l), 0))
$$;

create or replace function public._shipping_for(subtotal numeric) returns numeric language sql immutable as $$
  select case when subtotal >= 499 then 0 else 40 end::numeric
$$;

-- Appends a status change to the order
create or replace function public._set_status(p_order uuid, p_status text) returns void
language sql security definer set search_path = public as $$
  update orders set order_status = p_status,
    status_history = status_history || jsonb_build_array(jsonb_build_object('status', p_status, 'at', now()))
  where id = p_order
$$;

-- ---------- account ----------

create or replace function public.me() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  return jsonb_build_object('user', public._user_json(public._me(), true));
end $$;

create or replace function public.update_me(p_name text default null, p_phone text default null, p_store_name text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare p profiles := public._me();
begin
  update profiles set
    name = coalesce(nullif(trim(p_name), ''), name),
    phone = coalesce(p_phone, phone),
    store_name = case when role = 'seller' then coalesce(nullif(trim(p_store_name), ''), store_name) else store_name end
  where id = p.id returning * into p;
  return jsonb_build_object('user', public._user_json(p, true));
end $$;

create or replace function public.become_seller(p_store_name text, p_phone text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare p profiles := public._me();
begin
  if coalesce(trim(p_store_name), '') = '' then raise exception 'Store name is required'; end if;
  if p.role = 'admin' then raise exception 'Admins can already sell'; end if;
  update profiles set role = 'seller', store_name = trim(p_store_name), phone = coalesce(nullif(trim(p_phone), ''), phone)
  where id = p.id returning * into p;
  return jsonb_build_object('user', public._user_json(p, true));
end $$;

create or replace function public.add_address(
  p_full_name text, p_phone text, p_line1 text, p_city text, p_state text, p_pincode text,
  p_line2 text default null, p_is_default boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  p profiles := public._me();
  make_default boolean;
begin
  if coalesce(trim(p_full_name), '') = '' or coalesce(trim(p_phone), '') = '' or coalesce(trim(p_line1), '') = ''
     or coalesce(trim(p_city), '') = '' or coalesce(trim(p_state), '') = '' then
    raise exception 'Please fill in all required fields';
  end if;
  if p_pincode !~ '^\d{6}$' then raise exception 'Pincode must be 6 digits'; end if;
  make_default := p_is_default or not exists (select 1 from addresses where user_id = p.id);
  if make_default then update addresses set is_default = false where user_id = p.id; end if;
  insert into addresses (user_id, full_name, phone, line1, line2, city, state, pincode, is_default)
  values (p.id, trim(p_full_name), trim(p_phone), trim(p_line1), nullif(trim(p_line2), ''), trim(p_city), trim(p_state), p_pincode, make_default);
  return jsonb_build_object('addresses', public._user_json(p, true) -> 'addresses');
end $$;

create or replace function public.remove_address(p_address_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  p profiles := public._me();
  was_default boolean;
begin
  delete from addresses where id = p_address_id and user_id = p.id returning is_default into was_default;
  if was_default is null then raise exception 'Address not found'; end if;
  if was_default then
    update addresses set is_default = true
    where id = (select id from addresses where user_id = p.id order by created_at limit 1);
  end if;
  return jsonb_build_object('addresses', public._user_json(p, true) -> 'addresses');
end $$;

-- ---------- catalogue (public) ----------

create or replace function public.list_categories() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('categories', coalesce(jsonb_agg(
    jsonb_build_object('_id', id, 'name', name, 'slug', slug, 'icon', icon) order by name), '[]'::jsonb))
  from categories
$$;

-- Home feed: each category with its top products (best eco score first)
create or replace function public.home_feed(p_limit int default 12) returns jsonb
language sql stable security definer set search_path = public as $$
  with ranked as (
    select p, row_number() over (partition by p.category_id order by p.eco_score desc, p.created_at desc) as rn,
           count(*) over (partition by p.category_id) as total
    from products p where p.status = 'approved'
  )
  select jsonb_build_object('sections', coalesce(jsonb_agg(s order by s ->> 'name'), '[]'::jsonb))
  from (
    select jsonb_build_object(
      'name', c.name,
      'category', jsonb_build_object('_id', c.id, 'name', c.name, 'slug', c.slug, 'icon', c.icon),
      'total', max(r.total),
      'products', jsonb_agg(public._product_json(r.p) order by r.rn)) as s
    from ranked r join categories c on c.id = (r.p).category_id
    where r.rn <= least(greatest(p_limit, 1), 24)
    group by c.id
  ) x
$$;

create or replace function public.list_products(
  p_q text default null, p_category text default null, p_min_price numeric default null, p_max_price numeric default null,
  p_min_eco int default null, p_sort text default 'newest', p_page int default 1, p_limit int default 20)
returns jsonb language sql stable security definer set search_path = public as $$
  with opts as (
    select least(greatest(coalesce(p_limit, 20), 1), 50) as lim, greatest(coalesce(p_page, 1), 1) as pg, nullif(trim(p_q), '') as q
  ),
  hits as (
    select p,
      row_number() over (order by
        case when p_sort = 'price_asc' then p.price end asc,
        case when p_sort = 'price_desc' then p.price end desc,
        case when p_sort = 'eco' then p.eco_score end desc,
        case when p_sort = 'rating' then p.rating_avg end desc,
        case when p_sort = 'rating' then p.rating_count end desc,
        p.created_at desc) as ord,
      count(*) over () as total
    from products p join categories c on c.id = p.category_id, opts
    where p.status = 'approved'
      and (opts.q is null or p.title ilike '%' || opts.q || '%' or p.description ilike '%' || opts.q || '%'
           or p.materials ilike '%' || opts.q || '%')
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
    'total', coalesce((select max(h.total) from hits h), 0))
  from opts
$$;

-- Non-approved products are only visible to their seller and admins
create or replace function public.get_product(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  p products;
  viewer profiles;
begin
  select * into p from products where id = p_id;
  if p.id is null then raise exception 'Product not found'; end if;
  if p.status <> 'approved' then
    select * into viewer from profiles where id = auth.uid();
    if viewer.id is null or not (viewer.id = p.seller_id or viewer.role = 'admin') then raise exception 'Product not found'; end if;
  end if;
  return jsonb_build_object('product', public._product_json(p));
end $$;

create or replace function public.product_meta() returns jsonb language sql immutable as $$
  select jsonb_build_object('certifications',
    jsonb_build_array('FSC', 'GOTS', 'Fair Trade', 'USDA Organic', 'Energy Star', 'Cradle to Cradle', 'B Corp', 'Vegan'))
$$;

create or replace function public.list_reviews(p_product_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('reviews', coalesce(jsonb_agg(jsonb_build_object(
    '_id', r.id, 'product', r.product_id, 'user', jsonb_build_object('_id', u.id, 'name', u.name),
    'rating', r.rating, 'comment', r.comment, 'createdAt', r.created_at) order by r.created_at desc), '[]'::jsonb))
  from (select * from reviews where product_id = p_product_id order by created_at desc limit 50) r
  join profiles u on u.id = r.user_id
$$;

-- ---------- seller ----------

create or replace function public._require_seller() returns profiles
language plpgsql security definer set search_path = public as $$
declare p profiles := public._me();
begin
  if p.role not in ('seller', 'admin') then raise exception 'You do not have permission to do this'; end if;
  return p;
end $$;

create or replace function public.my_products(p_status text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me profiles := public._require_seller();
begin
  return jsonb_build_object('products', coalesce((
    select jsonb_agg(public._product_json(p) order by p.created_at desc)
    from products p where p.seller_id = me.id and (p_status is null or p.status = p_status)), '[]'::jsonb));
end $$;

-- Applies the editable fields of an app payload ({title, description, price, mrp, stock, images, category, ecoAttributes})
create or replace function public._apply_product(p products, d jsonb) returns products
language plpgsql immutable as $$
declare eco jsonb := d -> 'ecoAttributes';
begin
  if d ? 'title' then p.title := trim(d ->> 'title'); end if;
  if d ? 'description' then p.description := trim(d ->> 'description'); end if;
  if d ? 'price' then p.price := (d ->> 'price')::numeric; end if;
  if d ? 'mrp' then p.mrp := nullif(d ->> 'mrp', '')::numeric; end if;
  if d ? 'stock' then p.stock := (d ->> 'stock')::numeric::int; end if;
  if d ? 'images' then p.images := array(select jsonb_array_elements_text(d -> 'images') limit 5); end if;
  if d ? 'category' then p.category_id := (d ->> 'category')::uuid; end if;
  if jsonb_typeof(eco) = 'object' then
    if eco ? 'materials' then p.materials := coalesce(eco ->> 'materials', ''); end if;
    if eco ? 'certifications' then p.certifications := array(select distinct jsonb_array_elements_text(eco -> 'certifications')); end if;
    if eco ? 'recyclable' then p.recyclable := coalesce((eco ->> 'recyclable')::boolean, false); end if;
    if eco ? 'biodegradable' then p.biodegradable := coalesce((eco ->> 'biodegradable')::boolean, false); end if;
    if eco ? 'plasticFree' then p.plastic_free := coalesce((eco ->> 'plasticFree')::boolean, false); end if;
    if eco ? 'locallyMade' then p.locally_made := coalesce((eco ->> 'locallyMade')::boolean, false); end if;
    if eco ? 'carbonFootprintKg' then p.carbon_footprint_kg := nullif(eco ->> 'carbonFootprintKg', '')::numeric; end if;
  end if;
  return p;
end $$;

create or replace function public._check_product(p products) returns void language plpgsql immutable as $$
begin
  if coalesce(p.title, '') = '' then raise exception 'Title is required'; end if;
  if coalesce(p.description, '') = '' then raise exception 'Description is required'; end if;
  if p.price is null or p.price < 1 then raise exception 'Price must be at least 1'; end if;
  if p.stock is null or p.stock < 0 then raise exception 'Stock must be 0 or more'; end if;
  if p.category_id is null then raise exception 'Category is required'; end if;
  if not (coalesce(p.certifications, '{}') <@ array['FSC', 'GOTS', 'Fair Trade', 'USDA Organic', 'Energy Star', 'Cradle to Cradle', 'B Corp', 'Vegan']) then
    raise exception 'Unknown certification';
  end if;
end $$;

create or replace function public.create_product(p_data jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._require_seller();
  p products;
begin
  p.images := '{}';
  p.materials := '';
  p.certifications := '{}';
  p.recyclable := false;
  p.biodegradable := false;
  p.plastic_free := false;
  p.locally_made := false;
  p := public._apply_product(p, p_data);
  perform public._check_product(p);
  if not exists (select 1 from categories where id = p.category_id) then raise exception 'Category not found'; end if;
  insert into products (seller_id, category_id, title, description, price, mrp, stock, images, materials, certifications,
                        recyclable, biodegradable, plastic_free, locally_made, carbon_footprint_kg, status)
  values (me.id, p.category_id, p.title, p.description, p.price, p.mrp, p.stock, p.images, p.materials, p.certifications,
          p.recyclable, p.biodegradable, p.plastic_free, p.locally_made, p.carbon_footprint_kg,
          -- Admin-created products skip moderation
          case when me.role = 'admin' then 'approved' else 'pending' end)
  returning * into p;
  return jsonb_build_object('product', public._product_json(p));
end $$;

create or replace function public._owned_product(p_id uuid, me profiles) returns products
language plpgsql security definer set search_path = public as $$
declare p products;
begin
  select * into p from products where id = p_id for update;
  if p.id is null then raise exception 'Product not found'; end if;
  if me.role <> 'admin' and p.seller_id <> me.id then raise exception 'You can only manage your own products'; end if;
  return p;
end $$;

create or replace function public.update_product(p_id uuid, p_data jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._require_seller();
  p products := public._owned_product(p_id, me);
  -- Stock-only edits don't need re-approval; content edits do
  content_changed boolean := p_data ?| array['title', 'description', 'price', 'mrp', 'images', 'category', 'ecoAttributes'];
begin
  p := public._apply_product(p, p_data);
  perform public._check_product(p);
  update products set category_id = p.category_id, title = p.title, description = p.description, price = p.price,
    mrp = p.mrp, stock = p.stock, images = p.images, materials = p.materials, certifications = p.certifications,
    recyclable = p.recyclable, biodegradable = p.biodegradable, plastic_free = p.plastic_free, locally_made = p.locally_made,
    carbon_footprint_kg = p.carbon_footprint_kg,
    status = case when content_changed and me.role <> 'admin' then 'pending' else status end,
    rejection_reason = case when content_changed and me.role <> 'admin' then null else rejection_reason end
  where id = p.id returning * into p;
  return jsonb_build_object('product', public._product_json(p));
end $$;

create or replace function public.delete_product(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._require_seller();
  p products := public._owned_product(p_id, me);
begin
  delete from products where id = p.id;
  return jsonb_build_object('message', 'Product deleted');
end $$;

-- ---------- cart ----------

create or replace function public.get_cart() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  return jsonb_build_object('cart', public._cart_json((public._me()).id));
end $$;

create or replace function public.cart_add(p_product_id uuid, p_qty int default 1) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._me();
  p products;
  new_qty int;
begin
  select * into p from products where id = p_product_id;
  if p.id is null or p.status <> 'approved' then raise exception 'Product not available'; end if;
  new_qty := coalesce((select qty from cart_items where user_id = me.id and product_id = p.id), 0) + greatest(coalesce(p_qty, 1), 1);
  if new_qty > p.stock then raise exception 'Only % left in stock', p.stock; end if;
  insert into cart_items (user_id, product_id, qty) values (me.id, p.id, new_qty)
  on conflict (user_id, product_id) do update set qty = excluded.qty;
  return jsonb_build_object('cart', public._cart_json(me.id));
end $$;

create or replace function public.cart_set_qty(p_product_id uuid, p_qty int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._me();
  stock int;
begin
  if coalesce(p_qty, 0) < 1 then raise exception 'Quantity must be at least 1'; end if;
  select p.stock into stock from products p where p.id = p_product_id;
  if stock is null then raise exception 'Product not found'; end if;
  if p_qty > stock then raise exception 'Only % left in stock', stock; end if;
  update cart_items set qty = p_qty where user_id = me.id and product_id = p_product_id;
  if not found then raise exception 'Item not in cart'; end if;
  return jsonb_build_object('cart', public._cart_json(me.id));
end $$;

create or replace function public.cart_remove(p_product_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me profiles := public._me();
begin
  delete from cart_items where user_id = me.id and product_id = p_product_id;
  return jsonb_build_object('cart', public._cart_json(me.id));
end $$;

create or replace function public.cart_clear() returns jsonb
language plpgsql security definer set search_path = public as $$
declare me profiles := public._me();
begin
  delete from cart_items where user_id = me.id;
  return jsonb_build_object('cart', public._cart_json(me.id));
end $$;

-- ---------- orders ----------

-- Creates an order from the cart, or from p_items ([{productId, qty}]) for "buy now".
-- Product rows are locked so concurrent orders can't oversell; stock is reserved in the same transaction.
create or replace function public.place_order(p_address_id uuid, p_payment_method text, p_items jsonb default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._me();
  a addresses;
  from_cart boolean := p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0;
  line record;
  sub numeric := 0;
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

  insert into orders (buyer_id, shipping_address, subtotal, shipping, total, payment_method, stock_reserved, from_cart,
                      order_status, status_history)
  values (me.id,
          jsonb_build_object('fullName', a.full_name, 'phone', a.phone, 'line1', a.line1, 'line2', coalesce(a.line2, ''),
                             'city', a.city, 'state', a.state, 'pincode', a.pincode),
          sub, public._shipping_for(sub), sub + public._shipping_for(sub), p_payment_method, true, from_cart,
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

create or replace function public.my_orders() returns jsonb
language plpgsql security definer set search_path = public as $$
declare me profiles := public._me();
begin
  return jsonb_build_object('orders', coalesce((
    select jsonb_agg(public._order_json(o) order by o.created_at desc) from orders o where o.buyer_id = me.id), '[]'::jsonb));
end $$;

-- Orders containing the seller's products; unpaid online orders stay hidden until paid
create or replace function public.seller_orders() returns jsonb
language plpgsql security definer set search_path = public as $$
declare me profiles := public._require_seller();
begin
  return jsonb_build_object('orders', coalesce((
    select jsonb_agg(public._order_json(o, me.id) order by o.created_at desc)
    from orders o
    where exists (select 1 from order_items i where i.order_id = o.id and i.seller_id = me.id)
      and (o.payment_method = 'cod' or o.payment_status in ('paid', 'refunded'))), '[]'::jsonb));
end $$;

create or replace function public.get_order(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._me();
  o orders;
begin
  select * into o from orders where id = p_id;
  if o.id is null or not (o.buyer_id = me.id or me.role = 'admin'
     or exists (select 1 from order_items i where i.order_id = o.id and i.seller_id = me.id)) then
    raise exception 'Order not found';
  end if;
  return jsonb_build_object('order', public._order_json(o));
end $$;

-- Releases stock and marks the order cancelled (refunded if it was paid). Refund money movement happens in the
-- cancel-order Edge Function before this runs.
create or replace function public._cancel(o orders, p_refund_id text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if o.stock_reserved then
    update products p set stock = p.stock + i.qty from order_items i where i.order_id = o.id and i.product_id = p.id;
  end if;
  update orders set stock_reserved = false,
    payment_status = case when payment_status = 'paid' then 'refunded' else payment_status end,
    refund_id = coalesce(p_refund_id, refund_id)
  where id = o.id;
  perform public._set_status(o.id, 'cancelled');
end $$;

-- Who may cancel: the buyer (placed/confirmed only), a seller of one of the items, or an admin
create or replace function public._check_can_cancel(o orders, me profiles) returns void
language plpgsql security definer set search_path = public as $$
declare is_seller boolean := exists (select 1 from order_items i where i.order_id = o.id and i.seller_id = me.id);
begin
  if o.id is null then raise exception 'Order not found'; end if;
  if not (o.buyer_id = me.id or is_seller or me.role = 'admin') then raise exception 'Not your order'; end if;
  if o.order_status not in ('placed', 'confirmed') then raise exception 'Order cannot be cancelled once %', o.order_status; end if;
end $$;

create or replace function public.cancel_order(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._me();
  o orders;
begin
  select * into o from orders where id = p_id for update;
  perform public._check_can_cancel(o, me);
  -- Paid online orders need a refund first: the app sends those to the cancel-order Edge Function
  if o.payment_status = 'paid' and o.payment_method = 'online' then raise exception 'REFUND_REQUIRED'; end if;
  perform public._cancel(o, null);
  select * into o from orders where id = p_id;
  return jsonb_build_object('order', public._order_json(o));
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
  if me.role <> 'admin' and not exists (select 1 from order_items i where i.order_id = o.id and i.seller_id = me.id) then
    raise exception 'Not your order';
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

create or replace function public.add_review(p_product_id uuid, p_rating int, p_comment text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._me();
  r reviews;
begin
  if p_rating is null or p_rating not between 1 and 5 then raise exception 'Rating must be 1-5'; end if;
  if not exists (select 1 from orders o join order_items i on i.order_id = o.id
                 where o.buyer_id = me.id and o.order_status = 'delivered' and i.product_id = p_product_id) then
    raise exception 'You can review a product after it is delivered to you';
  end if;
  insert into reviews (product_id, user_id, rating, comment) values (p_product_id, me.id, p_rating, nullif(trim(p_comment), ''))
  on conflict (product_id, user_id) do update set rating = excluded.rating, comment = excluded.comment
  returning * into r;
  update products set
    rating_avg = coalesce((select round(avg(rating)::numeric, 1) from reviews where product_id = p_product_id), 0),
    rating_count = (select count(*) from reviews where product_id = p_product_id)
  where id = p_product_id;
  return jsonb_build_object('review', jsonb_build_object('_id', r.id, 'product', r.product_id, 'user', me.id,
    'rating', r.rating, 'comment', r.comment, 'createdAt', r.created_at));
end $$;

-- ---------- for Edge Functions only (service role) ----------

-- Marks an online order paid and confirmed; idempotent
create or replace function public.mark_order_paid(p_order_id uuid, p_payment_id text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o orders;
begin
  select * into o from orders where id = p_order_id for update;
  if o.id is null then raise exception 'Order not found'; end if;
  if o.payment_status <> 'paid' and o.order_status <> 'cancelled' then
    update orders set payment_status = 'paid', payment_id = p_payment_id, paid_at = now() where id = o.id;
    perform public._set_status(o.id, 'confirmed');
    if o.from_cart then delete from cart_items where user_id = o.buyer_id; end if;
  end if;
  select * into o from orders where id = p_order_id;
  return jsonb_build_object('order', public._order_json(o));
end $$;

-- Cancels after the Edge Function has refunded the payment (permission checked against p_actor)
create or replace function public.cancel_order_tx(p_order_id uuid, p_actor uuid, p_refund_id text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  o orders;
  actor profiles;
begin
  select * into o from orders where id = p_order_id for update;
  select * into actor from profiles where id = p_actor;
  if actor.id is null or not actor.is_active then raise exception 'Not allowed'; end if;
  perform public._check_can_cancel(o, actor);
  perform public._cancel(o, p_refund_id);
  select * into o from orders where id = p_order_id;
  return jsonb_build_object('order', public._order_json(o));
end $$;

-- ---------- admin ----------

create or replace function public._require_admin() returns profiles
language plpgsql security definer set search_path = public as $$
declare p profiles := public._me();
begin
  if p.role <> 'admin' then raise exception 'You do not have permission to do this'; end if;
  return p;
end $$;

create or replace function public.admin_stats() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  return jsonb_build_object('stats', jsonb_build_object(
    'users', (select count(*) from profiles where role = 'buyer'),
    'sellers', (select count(*) from profiles where role = 'seller'),
    'products', (select count(*) from products where status = 'approved'),
    'pendingProducts', (select count(*) from products where status = 'pending'),
    'orders', (select count(*) from orders),
    'revenue', (select coalesce(sum(total), 0) from orders where payment_status = 'paid')));
end $$;

create or replace function public.admin_products(p_status text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  return jsonb_build_object('products', coalesce((
    select jsonb_agg(public._product_json(p, true) order by p.created_at desc)
    from (select * from products where p_status is null or status = p_status order by created_at desc limit 200) p), '[]'::jsonb));
end $$;

create or replace function public.admin_set_product_status(p_id uuid, p_status text, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare p products;
begin
  perform public._require_admin();
  if p_status not in ('approved', 'rejected', 'pending') then raise exception 'Invalid status'; end if;
  update products set status = p_status,
    rejection_reason = case when p_status = 'rejected' then coalesce(nullif(trim(p_reason), ''), 'Does not meet eco guidelines') end
  where id = p_id returning * into p;
  if p.id is null then raise exception 'Product not found'; end if;
  return jsonb_build_object('product', public._product_json(p, true));
end $$;

create or replace function public.admin_users(p_role text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  return jsonb_build_object('users', coalesce((
    select jsonb_agg(public._user_json(u) order by u.created_at desc)
    from (select * from profiles where p_role is null or role = p_role order by created_at desc limit 200) u), '[]'::jsonb));
end $$;

create or replace function public.admin_update_user(p_id uuid, p_is_active boolean default null, p_seller_verified boolean default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._require_admin();
  u profiles;
begin
  if p_id = me.id then raise exception 'You cannot modify your own admin account'; end if;
  update profiles set
    is_active = coalesce(p_is_active, is_active),
    seller_verified = case when role = 'seller' then coalesce(p_seller_verified, seller_verified) else seller_verified end
  where id = p_id returning * into u;
  if u.id is null then raise exception 'User not found'; end if;
  return jsonb_build_object('user', public._user_json(u));
end $$;

create or replace function public.admin_orders(p_status text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  return jsonb_build_object('orders', coalesce((
    select jsonb_agg(public._order_json(o) order by o.created_at desc)
    from (select * from orders where p_status is null or order_status = p_status order by created_at desc limit 200) o), '[]'::jsonb));
end $$;

create or replace function public.admin_save_category(p_name text, p_icon text default 'leaf', p_id uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c categories;
begin
  perform public._require_admin();
  if coalesce(trim(p_name), '') = '' then raise exception 'Name is required'; end if;
  if p_id is null then
    insert into categories (name, slug, icon)
    values (trim(p_name), trim(both '-' from regexp_replace(lower(trim(p_name)), '[^a-z0-9]+', '-', 'g')), coalesce(p_icon, 'leaf'))
    returning * into c;
  else
    update categories set name = trim(p_name), slug = trim(both '-' from regexp_replace(lower(trim(p_name)), '[^a-z0-9]+', '-', 'g')),
      icon = coalesce(p_icon, icon)
    where id = p_id returning * into c;
    if c.id is null then raise exception 'Category not found'; end if;
  end if;
  return jsonb_build_object('category', jsonb_build_object('_id', c.id, 'name', c.name, 'slug', c.slug, 'icon', c.icon));
end $$;

create or replace function public.admin_delete_category(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform public._require_admin();
  if exists (select 1 from products where category_id = p_id) then raise exception 'Category has products; move them first'; end if;
  delete from categories where id = p_id;
  if not found then raise exception 'Category not found'; end if;
  return jsonb_build_object('message', 'Category deleted');
end $$;

-- ---------- storage: sellers upload product photos into their own folder ----------

do $$ begin
  if exists (select 1 from information_schema.tables where table_schema = 'storage' and table_name = 'objects') then
    drop policy if exists "sellers upload product images" on storage.objects;
    create policy "sellers upload product images" on storage.objects for insert to authenticated
      with check (
        bucket_id = 'product-images'
        and (storage.foldername(name))[1] = auth.uid()::text
        and exists (select 1 from public.profiles p where p.id = auth.uid() and p.role in ('seller', 'admin') and p.is_active)
      );
  end if;
end $$;

-- ---------- permissions ----------

-- Nothing is callable unless granted below
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f'
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
  end loop;
end $$;

grant execute on function
  public.list_categories(), public.home_feed(int), public.get_product(uuid), public.product_meta(), public.list_reviews(uuid),
  public.list_products(text, text, numeric, numeric, int, text, int, int)
  to anon, authenticated;

grant execute on function
  public.me(), public.update_me(text, text, text), public.become_seller(text, text),
  public.add_address(text, text, text, text, text, text, text, boolean), public.remove_address(uuid),
  public.my_products(text), public.create_product(jsonb), public.update_product(uuid, jsonb), public.delete_product(uuid),
  public.get_cart(), public.cart_add(uuid, int), public.cart_set_qty(uuid, int), public.cart_remove(uuid), public.cart_clear(),
  public.place_order(uuid, text, jsonb), public.my_orders(), public.seller_orders(), public.get_order(uuid),
  public.cancel_order(uuid), public.update_order_status(uuid, text), public.add_review(uuid, int, text),
  public.admin_stats(), public.admin_products(text), public.admin_set_product_status(uuid, text, text),
  public.admin_users(text), public.admin_update_user(uuid, boolean, boolean), public.admin_orders(text),
  public.admin_save_category(text, text, uuid), public.admin_delete_category(uuid)
  to authenticated;

grant execute on function public.mark_order_paid(uuid, text), public.cancel_order_tx(uuid, uuid, text) to service_role;
