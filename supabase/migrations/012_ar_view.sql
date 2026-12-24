-- "View in your room" (AR): products get real-world dimensions and a link to a life-size AR model.
-- Sizes entered by sellers are exact; sizes filled in for the catalogue are typical sizes, flagged as
-- estimates so the app can say "approx.". The AR model is built offline (tools/make-ar-models.js) and is
-- cleared whenever the size or photos change, so it is always rebuilt at the right scale.

alter table public.products add column if not exists width_cm  numeric(6, 1) check (width_cm  is null or width_cm  between 0.5 and 500);
alter table public.products add column if not exists height_cm numeric(6, 1) check (height_cm is null or height_cm between 0.5 and 500);
alter table public.products add column if not exists depth_cm  numeric(6, 1) check (depth_cm  is null or depth_cm  between 0.5 and 500);
alter table public.products add column if not exists size_estimated boolean not null default false;
alter table public.products add column if not exists ar_model text;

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
    'dimensions', case when p.width_cm is null or p.height_cm is null then null else jsonb_build_object(
      'width', p.width_cm, 'height', p.height_cm, 'depth', p.depth_cm, 'estimated', p.size_estimated) end,
    'arModel', p.ar_model,
    'ecoScore', p.eco_score, 'status', p.status, 'rejectionReason', p.rejection_reason,
    'ratingAvg', p.rating_avg, 'ratingCount', p.rating_count, 'createdAt', p.created_at, 'updatedAt', p.updated_at)
  from categories c, profiles u
  where c.id = p.category_id and u.id = p.seller_id
$$;

-- Sellers can enter the real size: {"dimensions": {"width": 30, "height": 2, "depth": 20}} (cm)
create or replace function public._apply_product(p products, d jsonb) returns products
language plpgsql immutable as $$
declare
  eco jsonb := d -> 'ecoAttributes';
  dim jsonb := d -> 'dimensions';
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
  if d ? 'dimensions' then
    p.width_cm := nullif(dim ->> 'width', '')::numeric;
    p.height_cm := nullif(dim ->> 'height', '')::numeric;
    p.depth_cm := nullif(dim ->> 'depth', '')::numeric;
    p.size_estimated := false; -- entered by the seller
  end if;
  -- A new size or new photos make the AR model wrong: drop it so it is rebuilt
  if d ? 'dimensions' or d ? 'images' then p.ar_model := null; end if;
  return p;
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
  p.size_estimated := false;
  p := public._apply_product(p, p_data);
  perform public._check_product(p);
  if not exists (select 1 from categories where id = p.category_id) then raise exception 'Category not found'; end if;
  insert into products (seller_id, category_id, title, description, price, mrp, stock, images, materials, certifications,
                        recyclable, biodegradable, plastic_free, locally_made, carbon_footprint_kg,
                        width_cm, height_cm, depth_cm, size_estimated, status)
  values (me.id, p.category_id, p.title, p.description, p.price, p.mrp, p.stock, p.images, p.materials, p.certifications,
          p.recyclable, p.biodegradable, p.plastic_free, p.locally_made, p.carbon_footprint_kg,
          p.width_cm, p.height_cm, p.depth_cm, p.size_estimated,
          -- Admin-created products skip moderation
          case when me.role = 'admin' then 'approved' else 'pending' end)
  returning * into p;
  return jsonb_build_object('product', public._product_json(p));
end $$;

create or replace function public.update_product(p_id uuid, p_data jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me profiles := public._require_seller();
  p products := public._owned_product(p_id, me);
  -- Stock-only edits don't need re-approval; content edits do
  content_changed boolean := p_data ?| array['title', 'description', 'price', 'mrp', 'images', 'category', 'ecoAttributes', 'dimensions'];
begin
  p := public._apply_product(p, p_data);
  perform public._check_product(p);
  update products set category_id = p.category_id, title = p.title, description = p.description, price = p.price,
    mrp = p.mrp, stock = p.stock, images = p.images, materials = p.materials, certifications = p.certifications,
    recyclable = p.recyclable, biodegradable = p.biodegradable, plastic_free = p.plastic_free, locally_made = p.locally_made,
    carbon_footprint_kg = p.carbon_footprint_kg,
    width_cm = p.width_cm, height_cm = p.height_cm, depth_cm = p.depth_cm, size_estimated = p.size_estimated, ar_model = p.ar_model,
    status = case when content_changed and me.role <> 'admin' then 'pending' else status end,
    rejection_reason = case when content_changed and me.role <> 'admin' then null else rejection_reason end
  where id = p.id returning * into p;
  return jsonb_build_object('product', public._product_json(p));
end $$;
